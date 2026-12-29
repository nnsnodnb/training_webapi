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
    // POST /v1/users/sign-in/
    users.post("sign-in", use: signIn)
    // POST /v1/users/sign-in/totp/
    users.post("sign-in", "totp", use: signInTOTP)
    // POST /v1/users/sign-in/recovery-code/
    users.post("sign-in", "recovery-code", use: signInRecoveryCode)
    // POST /v1/users/refresh/
    users.post("refresh", use: refresh)

    let usersProtected = users.grouped(JWTBearerAuthenticator())
      .grouped(UserDTO.guardMiddleware())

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
    guard let username = data.username, let password = data.password else {
      throw Abort(.badGateway)
    }

    let authenticateUser: UserDTO
    // swiftlint:disable:next first_where
    if let user = try await User.query(on: request.db)
      .join(TOTP.self, on: \TOTP.$user.$id == \User.$id, method: .left)
      .filter(\.$username == username)
      .first() {
      do {
        guard try Argon2Swift.verifyHashString(password: password, hash: user.password) else {
          let body = ErrorResponse(error: "ユーザー名またはパスワードが間違っています。")
          let response = Response(status: .badRequest)
          try response.content.encode(body, as: .json)
          return response
        }
      } catch {
        // Wrong password
        let body = ErrorResponse(error: "ユーザー名またはパスワードが間違っています。")
        let response = Response(status: .badRequest)
        try response.content.encode(body, as: .json)
        return response
      }
      // 有効なTOTP設定があれば必須にする
      if let totp = try? user.joined(TOTP.self), totp.state == .enabled {
        let response = Response(status: .unauthorized)
        let userID = try user.requireID()
        let authTime = Date.now
        let mfaToken = try await request.jwt.sign(
          JWTPayload.generateSignInMFAToken(issuedAt: authTime, authTime: authTime, userID: userID)
        )

        let content = MFARequiredErrorResponse(mfaToken: mfaToken)
        try response.content.encode(content)
        return response
      }
      authenticateUser = user.toDTO()
    } else {
      let result = try Argon2Swift.hashPasswordString(password: password, salt: .newSalt(length: 32))
      let passwordHash = result.encodedString()
      let user = User(username: username, password: passwordHash)
      try await user.save(on: request.db)
      authenticateUser = user.toDTO()
    }
    request.auth.login(authenticateUser)

    let tokens = try await generateTokens(request: request, authTime: .now, userID: authenticateUser.id!)
    let res = Response(status: .ok)
    try res.content.encode(tokens, as: .json)
    return res
  }

  @Sendable
  func signInTOTP(request: Request) async throws -> Response {
    try AuthTOTPValidator.validate(content: request)
    let data = try request.content.decode(MFAToken.self, as: .json)

    let payload: JWTPayload
    do {
      payload = try await request.jwt.verify(data.mfaToken, as: JWTPayload.self)
      guard payload.tokenType.isSignInMFAToken else {
        throw Abort(.badRequest, reason: "invalid_mfa_token")
      }
    } catch {
      throw Abort(.badRequest, reason: "invalid_mfa_token")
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
    request.auth.login(totp.user.toDTO())

    let tokens = try await generateTokens(request: request, authTime: .now, userID: payload.userID)
    let response = Response(status: .ok)
    try response.content.encode(tokens, as: .json)
    return response
  }

  @Sendable
  func signInRecoveryCode(request: Request) async throws -> Response {
    try AuthRecoveryCodeValidator.validate(content: request)
    let data = try request.content.decode(MFAToken.self, as: .json)

    let payload: JWTPayload
    do {
      payload = try await request.jwt.verify(data.mfaToken, as: JWTPayload.self)
      guard payload.tokenType.isSignInMFAToken else {
        throw Abort(.badRequest, reason: "invalid_mfa_token")
      }
    } catch {
      throw Abort(.badRequest, reason: "invalid_mfa_token")
    }
    let tokens = try await request.db.transaction { database in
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

      request.auth.login(totp.user.toDTO())

      let tokens = try await generateTokens(request: request, authTime: .now, userID: payload.userID)
      return tokens
    }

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
  func reauth(request: Request) async throws -> Response {
    let user = try request.auth.require(UserDTO.self).toModel()
    let userID = try user.requireID()

    try ReauthValidator.validate(content: request)
    let dto = try request.content.decode(UserDTO.self, as: .json)
    guard let password = dto.password else {
      throw Abort(.internalServerError)
    }
    // パスワードの検証
    guard try Argon2Swift.verifyHashString(password: password, hash: user.password) else {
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
    let user = try request.auth.require(UserDTO.self).toModel()
    let userID = try user.requireID()
    let data = try request.content.decode(MFAToken.self, as: .json)

    let payload: JWTPayload
    do {
      payload = try await request.jwt.verify(data.mfaToken, as: JWTPayload.self)
      guard payload.tokenType.isReauthMFAToken else {
        throw Abort(.badRequest, reason: "invalid_mfa_token")
      }
    } catch {
      throw Abort(.badRequest, reason: "invalid_mfa_token")
    }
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
    request.auth.login(totp.user.toDTO())

    let tokens = try await generateTokens(request: request, authTime: .now, userID: payload.userID)
    let response = Response(status: .ok)
    try response.content.encode(tokens, as: .json)
    return response
  }

  @Sendable
  func reauthRecoveryCode(request: Request) async throws -> Response {
    let user = try request.auth.require(UserDTO.self).toModel()
    let userID = try user.requireID()
    let data = try request.content.decode(MFAToken.self, as: .json)

    let payload: JWTPayload
    do {
      payload = try await request.jwt.verify(data.mfaToken, as: JWTPayload.self)
      guard payload.tokenType.isReauthMFAToken else {
        throw Abort(.badRequest, reason: "invalid_mfa_token")
      }
    } catch {
      throw Abort(.badRequest, reason: "invalid_mfa_token")
    }
    guard userID == payload.userID else {
      throw Abort(.unauthorized)
    }

    let tokens = try await request.db.transaction { database in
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
      guard let recoveryCode = try await RecoveryCode.query(on: database)
        .join(User.self, on: \RecoveryCode.$user.$id == \User.$id)
        .filter(RecoveryCode.self, \.$code == hashedRecoveryCode)
        .filter(User.self, \.$id == payload.userID)
        .filter(RecoveryCode.self, \.$deleted == nil)
        .with(\.$user)
        .first()
      else {
        throw Abort(.badRequest, reason: "invalid_code")
      }
      // クエリで一致が見つかったので使用済み（論理削除）
      try await recoveryCode.delete(on: database)

      request.auth.login(recoveryCode.user.toDTO())

      let tokens = try await generateTokens(request: request, authTime: .now, userID: payload.userID)
      return tokens
    }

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

  private func generateTokens(request: Request, authTime: Date?, userID: UUID) async throws -> Tokens {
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
}
