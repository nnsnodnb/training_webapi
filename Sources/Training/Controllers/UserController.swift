//
//  UserController.swift
//  Training
//
//  Created by Yuya Oka on 2026/08/12.
//

import Argon2Swift
import Authentication
import Crypto
import Fluent
import JWT
import Vapor

struct UserController: RouteCollection {
  func boot(routes: any RoutesBuilder) throws {
    let users = routes.grouped("v1", "users")

    users.group("sign-in") { usersSignIn in
      // POST /v1/users/sign-in/
      usersSignIn.post(use: signIn)
      // POST /v1/users/sign-in/totp/
      usersSignIn.post("totp", use: signInTOTP)
      // POST /v1/users/sign-in/recovery-code/
      usersSignIn.post("recovery-code", use: signInRecoveryCode)
    }
    // POST /v1/users/refresh/
    users.post("refresh", use: refresh)

    users.group("sessions") { usersSession in
      // POST /v1/users/sessions/
      usersSession.post(use: sessions)
      // POST /v1/users/sessions/totp/
      usersSession.post("totp", use: sessionsTOTP)
      // POST /v1/users/sessions/recovery-code/
      usersSession.post("recovery-code", use: sessionsRecoveryCode)
    }

    let usersProtected = users.grouped(
      UserSessionAuthenticator(),
      CSRFMiddleware(),
      JWTBearerAuthenticator(),
      UserDTO.guardMiddleware(),
    )
    // DELETE /v1/users/sessions/
    usersProtected.delete("sessions", use: deleteSession)

    usersProtected.group("reauth") { usersReauth in
      // POST /v1/users/reauth/
      usersReauth.post(use: reauth)
      // POST /v1/users/reauth/totp/
      usersReauth.post("totp", use: reauthTOTP)
      // POST /v1/users/reauth/recovery-code/
      usersReauth.post("recovery-code", use: reauthRecoveryCode)
    }

    usersProtected.group("me") { userMe in
      // DELETE /v1/users/me/
      userMe.delete(use: deleteMe)
    }
  }

  @Sendable
  func signIn(request: Request) async throws -> Response {
    try SignInValidator.validate(content: request)
    let data = try request.content.decode(UserDTO.self)

    let user = try await getOrCreateUser(request: request, data: data)
    let userID = try user.requireID()
    request.auth.login(user.toDTO())

    let tokens = try await generateTokens(request: request, authTime: .now, userID: userID)
    let res = Response(status: .ok)
    try res.content.encode(tokens, as: .json)
    return res
  }

  @Sendable
  func signInTOTP(request: Request) async throws -> Response {
    let user = try await verifySignInTOTPCode(request: request)
    let userID = try user.requireID()
    request.auth.login(user.toDTO())

    let tokens = try await generateTokens(request: request, authTime: .now, userID: userID)
    let response = Response(status: .ok)
    try response.content.encode(tokens, as: .json)
    return response
  }

  @Sendable
  func signInRecoveryCode(request: Request) async throws -> Response {
    let user = try await verifySignInRecoveryCode(request: request)
    let userID = try user.requireID()
    request.auth.login(user.toDTO())

    let tokens = try await generateTokens(request: request, authTime: .now, userID: userID)
    let response = Response(status: .ok)
    try response.content.encode(tokens, as: .json)
    return response
  }

  @Sendable
  func refresh(request: Request) async throws -> Response {
    try RefreshValidator.validate(content: request)
    let data = try request.content.decode(RefreshToken.self, as: .json)

    let payload: JWTPayload
    do {
      payload = try await request.jwt.verify(data.refresh, as: JWTPayload.self)
      guard payload.tokenType.isRefreshToken else {
        throw Abort(.badRequest)
      }
    } catch {
      let body = ErrorResponse(error: "refreshが無効または期限切れです。")
      let response = Response(status: .badRequest)
      try response.content.encode(body, as: .json)
      return response
    }
    guard let user = try await User.find(payload.userID, on: request.db) else {
      return Response(status: .notFound)
    }
    request.auth.login(user.toDTO())
    let tokens = try await generateTokens(request: request, authTime: payload.authTime.value, userID: payload.userID)
    let response = Response(status: .ok)
    try response.content.encode(tokens, as: .json)
    return response
  }

  @Sendable
  func sessions(request: Request) async throws -> Response {
    try SignInValidator.validate(content: request)
    let data = try request.content.decode(UserDTO.self)

    let user = try await getOrCreateUser(request: request, data: data).toDTO()
    return try await setCookiesResponse(request: request, user: user)
  }

  @Sendable
  func sessionsTOTP(request: Request) async throws -> Response {
    let user = try await verifySignInTOTPCode(request: request)

    return try await setCookiesResponse(request: request, user: user.toDTO())
  }

  @Sendable
  func sessionsRecoveryCode(request: Request) async throws -> Response {
    let user = try await verifySignInRecoveryCode(request: request)

    return try await setCookiesResponse(request: request, user: user.toDTO())
  }

  @Sendable
  func deleteSession(request: Request) async throws -> Response {
    request.auth.logout(UserDTO.self)
    request.session.destroy()
    return Response(status: .noContent)
  }

  @Sendable
  func reauth(request: Request) async throws -> Response {
    let user = try request.auth.require(UserDTO.self).toModel()
    let userID = try user.requireID()

    try ReauthValidator.validate(content: request)
    let dto = try request.content.decode(UserDTO.PasswordInput.self, as: .json)
    // パスワードの検証
    guard try Argon2Swift.verifyHashString(password: dto.password, hash: user.password) else {
      let body = ErrorResponse(error: "パスワードが間違っています。")
      let response = Response(status: .badRequest)
      try response.content.encode(body, as: .json)
      return response
    }
    // 有効なTOTP設定がなければトークンを発行する
    // swiftlint:disable:next contains_over_first_not_nil
    guard try await TOTP.query(on: request.db) // swiftlint:disable:this first_where
      .filter(\.$user.$id == userID)
      .filter(\.$state == .enabled)
      .first() == nil
    else {
      let response = Response(status: .unauthorized)
      let authTime = Date.now
      let mfaToken = try await request.jwt.sign(
        JWTPayload.generateReauthMFAToken(issuedAt: authTime, authTime: authTime, userID: userID)
      )

      let content = MFARequiredErrorResponse(mfaToken: mfaToken)
      try response.content.encode(content)
      return response
    }

    let response = Response(status: .ok)
    let tokens = try await generateTokens(request: request, authTime: .now, userID: userID)
    try response.content.encode(tokens, as: .json)
    return response
  }

  @Sendable
  func reauthTOTP(request: Request) async throws -> Response {
    let user = try await verifyReauthTOTPCode(request: request)
    let userID = try user.requireID()
    request.auth.login(user.toDTO())

    let tokens = try await generateTokens(request: request, authTime: .now, userID: userID)
    let response = Response(status: .ok)
    try response.content.encode(tokens, as: .json)
    return response
  }

  @Sendable
  func reauthRecoveryCode(request: Request) async throws -> Response {
    let user = try await verifyReauthRecoveryCode(request: request)
    let userID = try user.requireID()
    request.auth.login(user.toDTO())

    let tokens = try await generateTokens(request: request, authTime: .now, userID: userID)

    let response = Response(status: .ok)
    try response.content.encode(tokens, as: .json)
    return response
  }

  @Sendable
  func deleteMe(request: Request) async throws -> Response {
    let user = try request.auth.require(UserDTO.self).toModel()
    let userID = try user.requireID()
    try await user.delete(on: request.db)
    // ユーザーのアップロードフォルダを削除
    Swift::Task.detached(priority: .background) {
      let userDirectory = "\(request.application.directory.publicDirectory)images/\(userID.uuidString)/"
      guard FileManager.default.fileExists(atPath: userDirectory) else { return }
      try? FileManager.default.removeItem(atPath: userDirectory)
    }
    return Response(status: .noContent)
  }
}

private extension UserController {
  /// 既存ユーザーのパスワードを検証するか、新しいユーザーを作成します。
  ///
  /// 既存ユーザーに有効な TOTP 設定がある場合は、MFA トークンを含むエラーを送出します。
  ///
  /// - Parameters:
  ///   - request: データベースへのアクセスと MFA トークンの署名に使用するリクエスト。
  ///   - data: ユーザー名とパスワードを含む入力。
  /// - Returns: 検証済みまたは新規作成されたユーザー。
  /// - Throws: パスワードが不正な場合、MFA が必要な場合、またはデータベースや署名の処理に失敗した場合。
  func getOrCreateUser(request: Request, data: UserDTO) async throws -> User {
    // swiftlint:disable:next first_where
    if let user = try await User.query(on: request.db)
      .join(TOTP.self, on: \TOTP.$user.$id == \User.$id, method: .left)
      .filter(\.$username == data.username)
      .first() {
      do {
        guard try Argon2Swift.verifyHashString(password: data.password, hash: user.password) else {
          throw Abort(.badRequest, reason: "ユーザー名またはパスワードが間違っています。")
        }
      } catch {
        // Wrong password
        throw Abort(.badRequest, reason: "ユーザー名またはパスワードが間違っています。")
      }
      // 有効なTOTP設定があれば必須にする
      if let totp = try? user.joined(TOTP.self), totp.state == .enabled {
        let userID = try user.requireID()
        let authTime = Date.now
        let mfaToken = try await request.jwt.sign(
          JWTPayload.generateSignInMFAToken(issuedAt: authTime, authTime: authTime, userID: userID)
        )

        let content = MFARequiredErrorResponse(mfaToken: mfaToken)
        throw APIError(status: .unauthorized, content: content)
      }

      return user
    } else {
      let result = try Argon2Swift.hashPasswordString(password: data.password, salt: .newSalt(length: 32))
      let passwordHash = result.encodedString()
      let user = User(username: data.username, password: passwordHash)
      try await user.save(on: request.db)

      return user
    }
  }

  /// アクセストークンとリフレッシュトークンを発行します。
  ///
  /// - Parameters:
  ///   - request: トークンの署名に使用するリクエスト。
  ///   - authTime: 認証時刻。`nil` の場合はトークンの発行時刻を使用します。
  ///   - userID: トークンの対象ユーザーの ID。
  /// - Returns: 署名済みのアクセストークンとリフレッシュトークン。
  /// - Throws: トークンの署名に失敗した場合。
  func generateTokens(request: Request, authTime: Date?, userID: UUID) async throws -> Tokens {
    let issuedAt = Date(timeIntervalSince1970: Date.now.timeIntervalSince1970.rounded(.down))
    let authTime = authTime ?? issuedAt
    async let refreshToken = try request.jwt.sign(
      JWTPayload.generateRefreshToken(issuedAt: issuedAt, authTime: authTime, userID: userID)
    )
    async let accessToken = try request.jwt.sign(
      JWTPayload.generateAccessToken(issuedAt: issuedAt, authTime: authTime, userID: userID)
    )
    let tokens = Tokens(refreshToken: try await refreshToken, accessToken: try await accessToken)

    return tokens
  }

  /// MFA トークンを検証し、サインイン用であることを確認します。
  ///
  /// - Parameters:
  ///   - request: トークンの検証に使用するリクエスト。
  ///   - mfaToken: 検証する MFA トークン。
  /// - Returns: 検証済みのトークンのペイロード。
  /// - Throws: トークンの検証に失敗した場合、または用途がサインイン用でない場合。
  func verifySignInMFAToken(request: Request, mfaToken: String) async throws -> JWTPayload {
    do {
      let payload = try await request.jwt.verify(mfaToken, as: JWTPayload.self)
      guard payload.tokenType.isSignInMFAToken else {
        throw Abort(.badRequest, reason: "invalid_mfa_token")
      }
      return payload
    } catch {
      throw Abort(.badRequest, reason: "invalid_mfa_token")
    }
  }

  /// MFA トークンを検証し、再認証用であることを確認します。
  ///
  /// - Parameters:
  ///   - request: トークンの検証に使用するリクエスト。
  ///   - mfaToken: 検証する MFA トークン。
  /// - Returns: 検証済みのトークンのペイロード。
  /// - Throws: トークンの検証に失敗した場合、または用途が再認証用でない場合。
  func verifyReauthMFAToken(request: Request, mfaToken: String) async throws -> JWTPayload {
    do {
      let payload = try await request.jwt.verify(mfaToken, as: JWTPayload.self)
      guard payload.tokenType.isReauthMFAToken else {
        throw Abort(.badRequest, reason: "invalid_mfa_token")
      }
      return payload
    } catch {
      throw Abort(.badRequest, reason: "invalid_mfa_token")
    }
  }

  /// サインイン用 MFA トークンと TOTP コードを検証します。
  ///
  /// - Parameter request: MFA トークンと TOTP コードを含むリクエスト。
  /// - Returns: トークンとコードに対応するユーザー。
  /// - Throws: 入力、トークンまたはコードが不正な場合、有効な TOTP 設定がない場合、またはデータベース処理に失敗した場合。
  func verifySignInTOTPCode(request: Request) async throws -> User {
    try AuthTOTPValidator.validate(content: request)
    let data = try request.content.decode(MFAToken.self, as: .json)

    let payload = try await verifySignInMFAToken(request: request, mfaToken: data.mfaToken)
    // 有効なTOTP設定がなければ終了
    guard let totp = try await TOTP.query(on: request.db)
      .join(User.self, on: \TOTP.$user.$id == \User.$id)
      .filter(User.self, \.$id == payload.userID)
      .filter(TOTP.self, \.$state == .enabled)
      .with(\.$user)
      .first()
    else {
      throw Abort(.conflict, reason: "totp_not_registered")
    }

    let key = SymmetricKey(data: totp.key)
    let authenticator = Authentication::TOTP(key: key, digest: .sha256, digits: .six, interval: 30)
    guard authenticator.generate(time: .now, range: 1).contains(data.code) else {
      throw Abort(.badRequest, reason: "invalid_code")
    }
    return totp.user
  }

  /// 再認証用 MFA トークンと TOTP コードを検証します。
  ///
  /// トークンのユーザーが、リクエストで認証済みのユーザーと一致することも確認します。
  ///
  /// - Parameter request: 認証済みユーザー、MFA トークンと TOTP コードを含むリクエスト。
  /// - Returns: トークンとコードに対応するユーザー。
  /// - Throws: 認証や入力の検証に失敗した場合、有効な TOTP 設定がない場合、またはデータベース処理に失敗した場合。
  func verifyReauthTOTPCode(request: Request) async throws -> User {
    let user = try request.auth.require(UserDTO.self).toModel()
    let userID = try user.requireID()
    try AuthTOTPValidator.validate(content: request)
    let data = try request.content.decode(MFAToken.self, as: .json)

    let payload = try await verifyReauthMFAToken(request: request, mfaToken: data.mfaToken)
    guard userID == payload.userID else {
      throw Abort(.unauthorized)
    }
    // 有効なTOTP設定がなければ終了
    guard let totp = try await TOTP.query(on: request.db)
      .join(User.self, on: \TOTP.$user.$id == \User.$id)
      .filter(User.self, \.$id == payload.userID)
      .filter(TOTP.self, \.$state == .enabled)
      .with(\.$user)
      .first()
    else {
      throw Abort(.conflict, reason: "totp_not_registered")
    }

    let key = SymmetricKey(data: totp.key)
    let authenticator = Authentication::TOTP(key: key, digest: .sha256, digits: .six, interval: 30)
    guard authenticator.generate(time: .now, range: 1).contains(data.code) else {
      throw Abort(.badRequest, reason: "invalid_code")
    }

    return totp.user
  }

  /// サインイン用 MFA トークンとリカバリーコードを検証します。
  ///
  /// 有効なリカバリーコードは使用済みとして論理削除します。
  ///
  /// - Parameter request: MFA トークンとリカバリーコードを含むリクエスト。
  /// - Returns: トークンとコードに対応するユーザー。
  /// - Throws: 入力、トークンまたはコードが不正な場合、有効な TOTP 設定がない場合、またはデータベース処理に失敗した場合。
  func verifySignInRecoveryCode(request: Request) async throws -> User {
    try AuthRecoveryCodeValidator.validate(content: request)
    let data = try request.content.decode(MFAToken.self, as: .json)

    let payload = try await verifySignInMFAToken(request: request, mfaToken: data.mfaToken)
    let user = try await request.db.transaction { database in
      // 有効なTOTP設定がなければ終了
      guard let totp = try await TOTP.query(on: database)
        .join(User.self, on: \TOTP.$user.$id == \User.$id)
        .filter(User.self, \.$id == payload.userID)
        .filter(TOTP.self, \.$state == .enabled)
        .with(\.$user)
        .first()
      else {
        throw Abort(.conflict, reason: "totp_not_registered")
      }
      let hashedRecoveryCode = RecoveryCode.hashed(data.code)
      // 使用済みでないリカバリーコードをハッシュから探す
      // swiftlint:disable:next first_where
      guard let recoveryCode = try await RecoveryCode.query(on: database)
        .join(User.self, on: \RecoveryCode.$user.$id == \User.$id)
        .filter(RecoveryCode.self, \.$code == hashedRecoveryCode)
        .filter(User.self, \.$id == payload.userID)
        .filter(RecoveryCode.self, \.$deleted == nil)
        .first()
      else {
        throw Abort(.badRequest, reason: "invalid_code")
      }
      // クエリで一致が見つかったので使用済み（論理削除）
      try await recoveryCode.delete(on: database)
      return totp.user
    }

    return user
  }

  /// 再認証用 MFA トークンとリカバリーコードを検証します。
  ///
  /// トークンのユーザーと認証済みユーザーの一致を確認し、有効なコードを使用済みとして論理削除します。
  ///
  /// - Parameter request: 認証済みユーザー、MFA トークンとリカバリーコードを含むリクエスト。
  /// - Returns: 認証済みのユーザー。
  /// - Throws: 認証や入力の検証に失敗した場合、有効な TOTP 設定がない場合、またはデータベース処理に失敗した場合。
  func verifyReauthRecoveryCode(request: Request) async throws -> User {
    let user = try request.auth.require(UserDTO.self).toModel()
    let userID = try user.requireID()
    let data = try request.content.decode(MFAToken.self, as: .json)

    let payload = try await verifyReauthMFAToken(request: request, mfaToken: data.mfaToken)
    guard userID == payload.userID else {
      throw Abort(.unauthorized)
    }

    try await request.db.transaction { database in
      // 有効なTOTP設定がなければ終了
      // swiftlint:disable:next contains_over_first_not_nil
      guard try await TOTP.query(on: database) // swiftlint:disable:this first_where
        .join(User.self, on: \TOTP.$user.$id == \User.$id)
        .filter(User.self, \.$id == payload.userID)
        .filter(TOTP.self, \.$state == .enabled)
        .first() != nil
      else {
        throw Abort(.conflict, reason: "totp_not_registered")
      }
      let hashedRecoveryCode = RecoveryCode.hashed(data.code)
      // 使用済みでないリカバリーコードをハッシュから探す
      // swiftlint:disable:next first_where
      guard let recoveryCode = try await RecoveryCode.query(on: database)
        .join(User.self, on: \RecoveryCode.$user.$id == \User.$id)
        .filter(RecoveryCode.self, \.$code == hashedRecoveryCode)
        .filter(User.self, \.$id == payload.userID)
        .filter(RecoveryCode.self, \.$deleted == nil)
        .first()
      else {
        throw Abort(.badRequest, reason: "invalid_code")
      }
      // クエリで一致が見つかったので使用済み（論理削除）
      try await recoveryCode.delete(on: database)
    }

    return user
  }

  /// ユーザーをセッションに認証し、CSRF トークンを含むレスポンスを作成します。
  ///
  /// 既存のセッションがある場合は破棄し、認証時刻と新しい CSRF トークンを設定します。
  ///
  /// - Parameters:
  ///   - request: セッションの更新に使用するリクエスト。
  ///   - user: セッションに認証するユーザー。
  /// - Returns: CSRF トークンを Cookie に設定した成功レスポンス。
  /// - Throws: 既存セッションの削除に失敗した場合。
  func setCookiesResponse(request: Request, user: UserDTO) async throws -> Response {
    // ログイン前のセッションIDは破棄して新しく発行する
    if let sessionID = request.session.id {
      try await SessionRecord.query(on: request.db)
        .filter(\.$key == sessionID)
        .delete()
      request.session.id = nil
    }

    request.session.data = .init()
    request.auth.login(user)
    request.session.authenticate(user)
    request.session.data["auth_time"] = Cookies.createAuthTime()
    let csrfToken = Cookies.createCsrfToken()
    request.session.data["csrf_token"] = csrfToken

    let response = Response(status: .ok)
    response.cookies["csrf-token"] = .init(
      string: csrfToken,
      maxAge: 60 * 60 * 24 * 7,
      isSecure: request.application.environment == .production,
      isHTTPOnly: false,
      sameSite: .lax,
    )

    return response
  }
}
