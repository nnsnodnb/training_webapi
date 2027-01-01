//
//  TestUserController.swift
//  Training
//
//  Created by Yuya Oka on 2026/08/13.
//

import Argon2Swift
import Authentication
import Crypto
import Fluent
import JWT
import Testing
@testable import Training
import VaporTesting

struct TestUserController {
  private func createUser(on app: Application, username: String = "nnsnodnb") async throws -> User {
    let result = try Argon2Swift.hashPasswordString(password: "very_secret_password", salt: .newSalt(length: 32))
    let user = User(username: username, password: result.encodedString())
    try await user.save(on: app.db)
    return user
  }

  private func createTOTP(
    on app: Application,
    for userID: User.IDValue,
    state: Training::TOTP.State = .enabled,
  ) async throws -> (Training::TOTP, Data) {
    let key = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
    let totp = Training::TOTP(key: key, state: state, userID: userID)
    try await totp.save(on: app.db)
    return (totp, key)
  }

  private func generateMFAToken(
    _ app: Application,
    for userID: User.IDValue,
    issuedAt: Date = .now,
    authTime: Date? = nil,
    reauth: Bool = false,
  ) async throws -> String {
    let authTime = authTime ?? issuedAt
    let payload = reauth
      ? JWTPayload.generateReauthMFAToken(issuedAt: issuedAt, authTime: authTime, userID: userID)
      : JWTPayload.generateSignInMFAToken(issuedAt: issuedAt, authTime: authTime, userID: userID)
    return try await app.jwt.keys.sign(payload)
  }

  private func generateAccessToken(_ app: Application, for userID: User.IDValue) async throws -> String {
    let date = Date.now
    return try await app.jwt.keys.sign(JWTPayload.generateAccessToken(issuedAt: date, authTime: date, userID: userID))
  }

  private func invalidTOTPCode(for key: Data) throws -> String {
    let authenticator = Authentication::TOTP(key: SymmetricKey(data: key), digest: .sha256, digits: .six, interval: 30)
    let validCodes = authenticator.generate(time: .now, range: 1)
    return try #require(
      (0...999_999)
        .map { String(format: "%06d", $0) }
        .first { !validCodes.contains($0) },
    )
  }

  private func sessionRecord(on app: Application, cookie: HTTPCookies.Value) async throws -> SessionRecord {
    try #require(
      // swiftlint:disable:next first_where
      try await SessionRecord.query(on: app.db)
        .filter(\.$key == .init(string: cookie.string))
        .first(),
    )
  }

  private func createSession(on app: Application, username: String = "nnsnodnb") async throws
    -> (session: HTTPCookies.Value, csrf: HTTPCookies.Value) {
    var session: HTTPCookies.Value?
    var csrf: HTTPCookies.Value?
    try await app.testing().test(
      .POST,
      "v1/users/sessions/",
      beforeRequest: { request in
        try request.content.encode(UserDTO(username: username, password: "very_secret_password"))
      },
      afterResponse: { response in
        #expect(response.status == .ok)
        session = response.headers.setCookie?["vapor-session"]
        csrf = response.headers.setCookie?["csrf-token"]
      },
    )
    return (try #require(session), try #require(csrf))
  }

  private func sessionHeaders(session: HTTPCookies.Value, csrf: HTTPCookies.Value) -> HTTPHeaders {
    var headers = HTTPHeaders()
    headers.cookie = ["vapor-session": session, "csrf-token": csrf]
    headers.add(name: "X-CSRF-Token", value: csrf.string)
    return headers
  }

  @Test("セッション作成はパスワードを検証してCookieを発行する")
  func sessionSignInValidatesPassword() async throws {
    try await withMigrationApp { app in
      let user = try await createUser(on: app)
      try await app.testing().test(
        .POST,
        "v1/users/sessions/",
        beforeRequest: { request in
          try request.content.encode(UserDTO(username: "nnsnodnb", password: "wrong_password"))
        },
        afterResponse: { response in
          #expect(response.status == .badRequest)
          #expect(response.headers.setCookie?["vapor-session"] == nil)
        },
      )

      let cookies = try await createSession(on: app)
      let session = try await sessionRecord(on: app, cookie: cookies.session)
      #expect(Session(data: session.data).authenticated(UserDTO.self) == user.username)
      #expect(session.data["csrf_token"] == cookies.csrf.string)
      #expect(session.data["auth_time"] != nil)
    }
  }

  @Test("TOTPコードを検証してセッションを作成する")
  func sessionSignInTOTPValidatesCode() async throws {
    try await withMigrationApp { app in
      let user = try await createUser(on: app)
      let userID = try user.requireID()
      let (_, key) = try await createTOTP(on: app, for: userID)
      let token = try await generateMFAToken(app, for: userID)
      let invalidCode = try invalidTOTPCode(for: key)
      let authenticator = Authentication::TOTP(key: SymmetricKey(data: key), digest: .sha256, digits: .six, interval: 30)

      try await app.testing().test(
        .POST,
        "v1/users/sessions/totp/",
        beforeRequest: { request in
          try request.content.encode(MFAToken(mfaToken: token, code: invalidCode))
        },
        afterResponse: { response in
          #expect(response.status == .badRequest)
          #expect(response.headers.setCookie?["vapor-session"] == nil)
        },
      )

      var sessionCookie: HTTPCookies.Value?
      var csrfCookie: HTTPCookies.Value?
      try await app.testing().test(
        .POST,
        "v1/users/sessions/totp/",
        beforeRequest: { request in
          try request.content.encode(MFAToken(mfaToken: token, code: authenticator.generate(time: .now)))
        },
        afterResponse: { response in
          #expect(response.status == .ok)
          sessionCookie = response.headers.setCookie?["vapor-session"]
          csrfCookie = response.headers.setCookie?["csrf-token"]
        },
      )
      let session = try await sessionRecord(on: app, cookie: try #require(sessionCookie))
      let csrf = try #require(csrfCookie)
      #expect(Session(data: session.data).authenticated(UserDTO.self) == user.username)
      #expect(session.data["csrf_token"] == csrf.string)
    }
  }

  @Test("リカバリーコードを検証してセッションを作成し、コードを消費する")
  func sessionSignInRecoveryCodeConsumesCode() async throws {
    try await withMigrationApp { app in
      let user = try await createUser(on: app)
      let userID = try user.requireID()
      _ = try await createTOTP(on: app, for: userID)
      let code = "ABCD-EFGH-JKLM"
      let recoveryCode = RecoveryCode(code: RecoveryCode.hashed(code), userID: userID)
      try await recoveryCode.save(on: app.db)
      let token = try await generateMFAToken(app, for: userID)

      try await app.testing().test(
        .POST,
        "v1/users/sessions/recovery-code/",
        beforeRequest: { request in
          try request.content.encode(MFAToken(mfaToken: token, code: "WXYZ-2345-6789"))
        },
        afterResponse: { response in
          #expect(response.status == .badRequest)
          #expect(response.headers.setCookie?["vapor-session"] == nil)
        },
      )
      #expect(try await RecoveryCode.query(on: app.db).filter(\.$deleted == nil).all().count == 1)

      var sessionCookie: HTTPCookies.Value?
      var csrfCookie: HTTPCookies.Value?
      try await app.testing().test(
        .POST,
        "v1/users/sessions/recovery-code/",
        beforeRequest: { request in
          try request.content.encode(MFAToken(mfaToken: token, code: code))
        },
        afterResponse: { response in
          #expect(response.status == .ok)
          sessionCookie = response.headers.setCookie?["vapor-session"]
          csrfCookie = response.headers.setCookie?["csrf-token"]
        },
      )
      let session = try await sessionRecord(on: app, cookie: try #require(sessionCookie))
      let csrf = try #require(csrfCookie)
      #expect(Session(data: session.data).authenticated(UserDTO.self) == user.username)
      #expect(session.data["csrf_token"] == csrf.string)
      #expect(try await RecoveryCode.query(on: app.db).filter(\.$deleted == nil).all().isEmpty)

      try await app.testing().test(
        .POST,
        "v1/users/sessions/recovery-code/",
        beforeRequest: { request in
          try request.content.encode(MFAToken(mfaToken: token, code: code))
        },
        afterResponse: { response in
          #expect(response.status == .badRequest)
        },
      )
    }
  }

  @Test("セッション削除は認証とCSRFトークンを要求する")
  func sessionDeleteRequiresAuthenticationAndCSRF() async throws {
    try await withMigrationApp { app in
      _ = try await createUser(on: app)
      try await app.testing().test(.DELETE, "v1/users/sessions/") { response in
        #expect(response.status == .unauthorized)
      }

      let cookies = try await createSession(on: app)
      var missingCSRF = HTTPHeaders()
      missingCSRF.cookie = ["vapor-session": cookies.session]
      try await app.testing().test(.DELETE, "v1/users/sessions/", headers: missingCSRF) { response in
        #expect(response.status == .forbidden)
      }
      _ = try await sessionRecord(on: app, cookie: cookies.session)

      try await app.testing().test(
        .DELETE,
        "v1/users/sessions/",
        headers: sessionHeaders(session: cookies.session, csrf: cookies.csrf),
      ) { response in
        #expect(response.status == .noContent)
      }
      // swiftlint:disable:next first_where
      let deleted = try await SessionRecord.query(on: app.db)
        .filter(\.$key == .init(string: cookies.session.string))
        .first()
      #expect(deleted == nil)
    }
  }

  @Test("セッション再認証は認証とCSRFトークンを要求する")
  func sessionReauthRequiresAuthenticationAndCSRF() async throws {
    try await withMigrationApp { app in
      _ = try await createUser(on: app)
      let cookies = try await createSession(on: app)
      var missingCSRF = HTTPHeaders()
      missingCSRF.cookie = ["vapor-session": cookies.session]

      for path in [
        "v1/users/sessions/reauth/",
        "v1/users/sessions/reauth/totp/",
        "v1/users/sessions/reauth/recovery-code/",
      ] {
        try await app.testing().test(.POST, path) { response in
          #expect(response.status == .unauthorized)
        }
        try await app.testing().test(.POST, path, headers: missingCSRF) { response in
          #expect(response.status == .forbidden)
        }
      }
    }
  }

  @Test("セッションのパスワード再認証は認証時刻を更新する")
  func sessionReauthValidatesPassword() async throws {
    try await withMigrationApp { app in
      let user = try await createUser(on: app)
      let cookies = try await createSession(on: app)
      let session = try await sessionRecord(on: app, cookie: cookies.session)
      session.data["auth_time"] = "1000000000"
      try await session.save(on: app.db)
      let headers = sessionHeaders(session: cookies.session, csrf: cookies.csrf)

      try await app.testing().test(
        .POST,
        "v1/users/sessions/reauth/",
        headers: headers,
        beforeRequest: { request in
          try request.content.encode(UserDTO.PasswordInput(password: "wrong_password"))
        },
        afterResponse: { response in
          #expect(response.status == .badRequest)
          #expect(response.headers.setCookie?["vapor-session"] == nil)
        },
      )
      let unchanged = try await sessionRecord(on: app, cookie: cookies.session)
      #expect(unchanged.data["auth_time"] == "1000000000")

      var newSession: HTTPCookies.Value?
      var newCSRF: HTTPCookies.Value?
      try await app.testing().test(
        .POST,
        "v1/users/sessions/reauth/",
        headers: headers,
        beforeRequest: { request in
          try request.content.encode(UserDTO.PasswordInput(password: "very_secret_password"))
        },
        afterResponse: { response in
          #expect(response.status == .ok)
          newSession = response.headers.setCookie?["vapor-session"]
          newCSRF = response.headers.setCookie?["csrf-token"]
        },
      )
      let newCookie = try #require(newSession)
      #expect(newCookie.string != cookies.session.string)
      let updated = try await sessionRecord(on: app, cookie: newCookie)
      #expect(Session(data: updated.data).authenticated(UserDTO.self) == user.username)
      let authTime = try #require(updated.data["auth_time"].flatMap(TimeInterval.init))
      #expect(authTime >= Date.now.addingTimeInterval(-5).timeIntervalSince1970)
      let csrf = try #require(newCSRF)
      #expect(updated.data["csrf_token"] == csrf.string)

      _ = try await createTOTP(on: app, for: try user.requireID())
      try await app.testing().test(
        .POST,
        "v1/users/sessions/reauth/",
        headers: sessionHeaders(session: newCookie, csrf: csrf),
        beforeRequest: { request in
          try request.content.encode(UserDTO.PasswordInput(password: "very_secret_password"))
        },
        afterResponse: { response in
          #expect(response.status == .unauthorized)
          let body = try response.content.decode(MFARequiredErrorResponse.self)
          #expect(body.reason == "mfa_required")
          let payload = try await app.jwt.keys.verify(body.mfaToken, as: JWTPayload.self)
          #expect(payload.userID == user.id)
          #expect(payload.tokenType.isReauthMFAToken)
        },
      )
    }
  }

  @Test("セッションのTOTP再認証はユーザーとコードを検証する")
  func sessionReauthTOTPValidatesUserAndCode() async throws {
    try await withMigrationApp { app in
      let user = try await createUser(on: app)
      let userID = try user.requireID()
      let other = try await createUser(on: app, username: "other-user")
      let cookies = try await createSession(on: app)
      let session = try await sessionRecord(on: app, cookie: cookies.session)
      session.data["auth_time"] = "1000000000"
      try await session.save(on: app.db)
      let (_, key) = try await createTOTP(on: app, for: userID)
      let token = try await generateMFAToken(app, for: userID, reauth: true)
      let otherToken = try await generateMFAToken(app, for: try other.requireID(), reauth: true)
      let signInToken = try await generateMFAToken(app, for: userID)
      let invalidCode = try invalidTOTPCode(for: key)
      let authenticator = Authentication::TOTP(key: SymmetricKey(data: key), digest: .sha256, digits: .six, interval: 30)
      let headers = sessionHeaders(session: cookies.session, csrf: cookies.csrf)

      try await app.testing().test(
        .POST,
        "v1/users/sessions/reauth/totp/",
        headers: headers,
        beforeRequest: { request in
          try request.content.encode(MFAToken(mfaToken: signInToken, code: authenticator.generate(time: .now)))
        },
        afterResponse: { response in
          #expect(response.status == .badRequest)
        },
      )
      try await app.testing().test(
        .POST,
        "v1/users/sessions/reauth/totp/",
        headers: headers,
        beforeRequest: { request in
          try request.content.encode(MFAToken(mfaToken: otherToken, code: authenticator.generate(time: .now)))
        },
        afterResponse: { response in
          #expect(response.status == .unauthorized)
        },
      )
      try await app.testing().test(
        .POST,
        "v1/users/sessions/reauth/totp/",
        headers: headers,
        beforeRequest: { request in
          try request.content.encode(MFAToken(mfaToken: token, code: invalidCode))
        },
        afterResponse: { response in
          #expect(response.status == .badRequest)
          #expect(response.headers.setCookie?["vapor-session"] == nil)
        },
      )
      let unchanged = try await sessionRecord(on: app, cookie: cookies.session)
      #expect(unchanged.data["auth_time"] == "1000000000")

      var newSession: HTTPCookies.Value?
      var newCSRF: HTTPCookies.Value?
      try await app.testing().test(
        .POST,
        "v1/users/sessions/reauth/totp/",
        headers: headers,
        beforeRequest: { request in
          try request.content.encode(MFAToken(mfaToken: token, code: authenticator.generate(time: .now)))
        },
        afterResponse: { response in
          #expect(response.status == .ok)
          newSession = response.headers.setCookie?["vapor-session"]
          newCSRF = response.headers.setCookie?["csrf-token"]
        },
      )
      let newCookie = try #require(newSession)
      #expect(newCookie.string != cookies.session.string)
      let updated = try await sessionRecord(on: app, cookie: newCookie)
      #expect(Session(data: updated.data).authenticated(UserDTO.self) == user.username)
      let authTime = try #require(updated.data["auth_time"].flatMap(TimeInterval.init))
      #expect(authTime >= Date.now.addingTimeInterval(-5).timeIntervalSince1970)
      let csrf = try #require(newCSRF)
      #expect(updated.data["csrf_token"] == csrf.string)
    }
  }

  @Test("セッションのリカバリーコード再認証はコードを消費する")
  func sessionReauthRecoveryCodeConsumesCode() async throws {
    try await withMigrationApp { app in
      let user = try await createUser(on: app)
      let userID = try user.requireID()
      let other = try await createUser(on: app, username: "other-user")
      let cookies = try await createSession(on: app)
      let session = try await sessionRecord(on: app, cookie: cookies.session)
      session.data["auth_time"] = "1000000000"
      try await session.save(on: app.db)
      _ = try await createTOTP(on: app, for: userID)
      let code = "ABCD-EFGH-JKLM"
      let recoveryCode = RecoveryCode(code: RecoveryCode.hashed(code), userID: userID)
      try await recoveryCode.save(on: app.db)
      let token = try await generateMFAToken(app, for: userID, reauth: true)
      let otherToken = try await generateMFAToken(app, for: try other.requireID(), reauth: true)
      let signInToken = try await generateMFAToken(app, for: userID)
      let headers = sessionHeaders(session: cookies.session, csrf: cookies.csrf)

      try await app.testing().test(
        .POST,
        "v1/users/sessions/reauth/recovery-code/",
        headers: headers,
        beforeRequest: { request in
          try request.content.encode(MFAToken(mfaToken: signInToken, code: code))
        },
        afterResponse: { response in
          #expect(response.status == .badRequest)
        },
      )
      try await app.testing().test(
        .POST,
        "v1/users/sessions/reauth/recovery-code/",
        headers: headers,
        beforeRequest: { request in
          try request.content.encode(MFAToken(mfaToken: otherToken, code: code))
        },
        afterResponse: { response in
          #expect(response.status == .unauthorized)
        },
      )
      try await app.testing().test(
        .POST,
        "v1/users/sessions/reauth/recovery-code/",
        headers: headers,
        beforeRequest: { request in
          try request.content.encode(MFAToken(mfaToken: token, code: "WXYZ-2345-6789"))
        },
        afterResponse: { response in
          #expect(response.status == .badRequest)
          #expect(response.headers.setCookie?["vapor-session"] == nil)
        },
      )
      #expect(try await RecoveryCode.query(on: app.db).filter(\.$deleted == nil).all().count == 1)
      let unchanged = try await sessionRecord(on: app, cookie: cookies.session)
      #expect(unchanged.data["auth_time"] == "1000000000")

      var newSession: HTTPCookies.Value?
      var newCSRF: HTTPCookies.Value?
      try await app.testing().test(
        .POST,
        "v1/users/sessions/reauth/recovery-code/",
        headers: headers,
        beforeRequest: { request in
          try request.content.encode(MFAToken(mfaToken: token, code: code))
        },
        afterResponse: { response in
          #expect(response.status == .ok)
          newSession = response.headers.setCookie?["vapor-session"]
          newCSRF = response.headers.setCookie?["csrf-token"]
        },
      )
      let newCookie = try #require(newSession)
      #expect(newCookie.string != cookies.session.string)
      let updated = try await sessionRecord(on: app, cookie: newCookie)
      #expect(Session(data: updated.data).authenticated(UserDTO.self) == user.username)
      let authTime = try #require(updated.data["auth_time"].flatMap(TimeInterval.init))
      #expect(authTime >= Date.now.addingTimeInterval(-5).timeIntervalSince1970)
      let csrf = try #require(newCSRF)
      #expect(updated.data["csrf_token"] == csrf.string)
      #expect(try await RecoveryCode.query(on: app.db).filter(\.$deleted == nil).all().isEmpty)

      try await app.testing().test(
        .POST,
        "v1/users/sessions/reauth/recovery-code/",
        headers: sessionHeaders(session: newCookie, csrf: csrf),
        beforeRequest: { request in
          try request.content.encode(MFAToken(mfaToken: token, code: code))
        },
        afterResponse: { response in
          #expect(response.status == .badRequest)
        },
      )
    }
  }

  @Test("セッションの認証時刻は同じユーザーなら維持し、別ユーザーなら更新する")
  func sessionSignInPreservesAuthTimeOnlyForSameUser() async throws {
    try await withMigrationApp { app in
      _ = try await createUser(on: app, username: "first-user")
      _ = try await createUser(on: app, username: "second-user")
      var sessionCookie: HTTPCookies.Value?
      let oldAuthTime = "1000000000"

      try await app.testing().test(
        .POST,
        "v1/users/sessions/",
        beforeRequest: { request in
          try request.content.encode(UserDTO(username: "first-user", password: "very_secret_password"))
        },
        afterResponse: { response in
          #expect(response.status == .ok)
          sessionCookie = response.headers.setCookie?["vapor-session"]
        },
      )

      let firstCookie = try #require(sessionCookie)
      let firstSession = try #require(
        // swiftlint:disable:next first_where
        try await SessionRecord.query(on: app.db)
          .filter(\.$key == .init(string: firstCookie.string))
          .first(),
      )
      let initialAuthTime = try #require(firstSession.data["auth_time"].flatMap(TimeInterval.init))
      #expect(initialAuthTime >= Date.now.addingTimeInterval(-5).timeIntervalSince1970)
      firstSession.data["auth_time"] = oldAuthTime
      try await firstSession.save(on: app.db)

      try await app.testing().test(
        .POST,
        "v1/users/sessions/",
        beforeRequest: { request in
          request.headers.cookie = ["vapor-session": firstCookie]
          try request.content.encode(UserDTO(username: "first-user", password: "very_secret_password"))
        },
        afterResponse: { response in
          #expect(response.status == .ok)
          sessionCookie = response.headers.setCookie?["vapor-session"]
        },
      )

      let secondCookie = try #require(sessionCookie)
      #expect(secondCookie.string != firstCookie.string)
      let secondSession = try #require(
        // swiftlint:disable:next first_where
        try await SessionRecord.query(on: app.db)
          .filter(\.$key == .init(string: secondCookie.string))
          .first(),
      )
      #expect(secondSession.data["auth_time"] == oldAuthTime)

      try await app.testing().test(
        .POST,
        "v1/users/sessions/",
        beforeRequest: { request in
          request.headers.cookie = ["vapor-session": secondCookie]
          try request.content.encode(UserDTO(username: "second-user", password: "very_secret_password"))
        },
        afterResponse: { response in
          #expect(response.status == .ok)
          sessionCookie = response.headers.setCookie?["vapor-session"]
        },
      )

      let thirdCookie = try #require(sessionCookie)
      #expect(thirdCookie.string != secondCookie.string)
      let thirdSession = try #require(
        // swiftlint:disable:next first_where
        try await SessionRecord.query(on: app.db)
          .filter(\.$key == .init(string: thirdCookie.string))
          .first(),
      )
      let switchedAuthTime = try #require(thirdSession.data["auth_time"].flatMap(TimeInterval.init))
      #expect(switchedAuthTime >= Date.now.addingTimeInterval(-5).timeIntervalSince1970)
    }
  }

  @Test("Test sign-in Route at first")
  func testSignInAtFirst() async throws {
    let dto = UserDTO(username: "nnsnodnb", password: "very_secret_password")

    try await withMigrationApp { app in
      var tokens: Tokens?
      try await app.testing().test(
        .POST,
        "v1/users/sign-in/",
        beforeRequest: { request in
          try request.content.encode(dto)
        },
        afterResponse: { response in
          #expect(response.status == .ok)
          let actual = try response.content.decode(Tokens.self)
          tokens = actual
          #expect(!actual.refreshToken.isEmpty)
          #expect(!actual.accessToken.isEmpty)
        },
      )

      let unwrappedTokens = try #require(tokens)
      // swiftlint:disable:next first_where
      let user = try await User.query(on: app.db)
        .filter(\.$username == "nnsnodnb")
        .first()
      let unwrappedUser = try #require(user)
      let userID = try unwrappedUser.requireID()

      let refreshTokenPayload = try await app.jwt.keys.verify(unwrappedTokens.refreshToken, as: JWTPayload.self)
      #expect(refreshTokenPayload.subject.value == userID.uuidString)
      #expect(refreshTokenPayload.audience.value == ["training-api"])
      #expect(refreshTokenPayload.expiration.value > Date.now)
      #expect(refreshTokenPayload.issuedAt.value < Date.now)
      #expect(refreshTokenPayload.authTime.value < Date.now)
      #expect(refreshTokenPayload.userID == userID)
      #expect(refreshTokenPayload.tokenType.value == "refresh")

      let accessTokenPayload = try await app.jwt.keys.verify(unwrappedTokens.accessToken, as: JWTPayload.self)
      #expect(accessTokenPayload.subject.value == userID.uuidString)
      #expect(accessTokenPayload.audience.value == ["training-api"])
      #expect(accessTokenPayload.expiration.value > Date.now)
      #expect(accessTokenPayload.issuedAt.value < Date.now)
      #expect(accessTokenPayload.authTime.value < Date.now)
      #expect(accessTokenPayload.userID == userID)
      #expect(accessTokenPayload.tokenType.value == "access")
    }
  }

  @Test("Test sign-in Route already user valid credential")
  func testSignInAlreadyUserValidCredential() async throws {
    let result = try Argon2Swift.hashPasswordString(password: "very_secret_password", salt: .newSalt(length: 32))
    var dto = UserDTO(username: "nnsnodnb", password: result.encodedString())

    try await withMigrationApp { app in
      try await dto.toModel().save(on: app.db)

      dto.password = "very_secret_password"

      try await app.testing().test(
        .POST,
        "v1/users/sign-in/",
        beforeRequest: { request in
          try request.content.encode(dto)
        },
        afterResponse: { response in
          #expect(response.status == .ok)
          let tokens = try response.content.decode(Tokens.self)
          #expect(!tokens.refreshToken.isEmpty)
          #expect(!tokens.accessToken.isEmpty)
        },
      )
    }
  }

  @Test("Test sign-in Route already user wrong credential")
  func testSignInAlreadyUserWrongCredential() async throws {
    let result = try Argon2Swift.hashPasswordString(password: "very_secret_password", salt: .newSalt(length: 32))
    var dto = UserDTO(username: "nnsnodnb", password: result.encodedString())

    try await withMigrationApp { app in
      try await dto.toModel().save(on: app.db)

      dto.password = "very_s3cret_password"

      try await app.testing().test(
        .POST,
        "v1/users/sign-in/",
        beforeRequest: { request in
          try request.content.encode(dto)
        },
        afterResponse: { response in
          #expect(response.status == .badRequest)
        },
      )
    }
  }

  @Test("サインイン時に有効なTOTP設定があればMFAを要求する")
  func signInRequiresTOTP() async throws {
    try await withMigrationApp { app in
      let user = try await createUser(on: app)
      let userID = try user.requireID()
      _ = try await createTOTP(on: app, for: userID)
      var mfaToken: String?

      try await app.testing().test(
        .POST,
        "v1/users/sign-in/",
        beforeRequest: { request in
          try request.content.encode(UserDTO(username: "nnsnodnb", password: "very_secret_password"))
        },
        afterResponse: { response in
          #expect(response.status == .unauthorized)
          let actual = try response.content.decode(MFARequiredErrorResponse.self)
          #expect(actual.reason == "mfa_required")
          mfaToken = actual.mfaToken
        },
      )

      let payload = try await app.jwt.keys.verify(try #require(mfaToken), as: JWTPayload.self)
      #expect(payload.userID == userID)
      #expect(payload.tokenType.value == "sign_in_mfa")
    }
  }

  @Test("サインイン時に待機中のTOTP設定はMFAを要求しない")
  func signInPendingTOTPDoesNotRequireMFA() async throws {
    try await withMigrationApp { app in
      let user = try await createUser(on: app)
      _ = try await createTOTP(on: app, for: try user.requireID(), state: .pending)

      try await app.testing().test(
        .POST,
        "v1/users/sign-in/",
        beforeRequest: { request in
          try request.content.encode(UserDTO(username: "nnsnodnb", password: "very_secret_password"))
        },
        afterResponse: { response in
          #expect(response.status == .ok)
          let actual = try response.content.decode(Tokens.self)
          #expect(!actual.accessToken.isEmpty)
        },
      )
    }
  }

  @Test("有効なMFAトークンとTOTPコードでサインインする")
  func signInTOTP() async throws {
    try await withMigrationApp { app in
      let user = try await createUser(on: app)
      let userID = try user.requireID()
      let (_, key) = try await createTOTP(on: app, for: userID)
      let previousAuthTime = Date.now.addingTimeInterval(-15 * 60)
      let mfaToken = try await generateMFAToken(app, for: userID, authTime: previousAuthTime)
      let authenticator = Authentication::TOTP(key: SymmetricKey(data: key), digest: .sha256, digits: .six, interval: 30)
      let code = authenticator.generate(time: .now)

      try await app.testing().test(
        .POST,
        "v1/users/sign-in/totp/",
        beforeRequest: { request in
          try request.content.encode(MFAToken(mfaToken: mfaToken, code: code))
        },
        afterResponse: { response in
          #expect(response.status == .ok)
          let actual = try response.content.decode(Tokens.self)
          let payload = try await app.jwt.keys.verify(actual.accessToken, as: JWTPayload.self)
          #expect(payload.userID == userID)
          #expect(payload.tokenType.value == "access")
          #expect(payload.authTime.value > previousAuthTime)
        },
      )
    }
  }

  @Test("サインイン用でないMFAトークンはTOTPサインインに使用できない")
  func signInTOTPWithWrongTokenType() async throws {
    try await withMigrationApp { app in
      let user = try await createUser(on: app)
      let userID = try user.requireID()
      let (_, key) = try await createTOTP(on: app, for: userID)
      let accessToken = try await generateAccessToken(app, for: userID)
      let authenticator = Authentication::TOTP(key: SymmetricKey(data: key), digest: .sha256, digits: .six, interval: 30)
      let code = authenticator.generate(time: .now)

      try await app.testing().test(
        .POST,
        "v1/users/sign-in/totp/",
        beforeRequest: { request in
          try request.content.encode(MFAToken(mfaToken: accessToken, code: code))
        },
        afterResponse: { response in
          #expect(response.status == .badRequest)
        },
      )
    }
  }

  @Test("有効なTOTPがないユーザーはMFAサインインできない")
  func signInTOTPWithoutTOTP() async throws {
    try await withMigrationApp { app in
      let user = try await createUser(on: app)
      let userID = try user.requireID()
      let mfaToken = try await generateMFAToken(app, for: userID)

      try await app.testing().test(
        .POST,
        "v1/users/sign-in/totp/",
        beforeRequest: { request in
          try request.content.encode(MFAToken(mfaToken: mfaToken, code: "123456"))
        },
        afterResponse: { response in
          #expect(response.status == .conflict)
        },
      )
    }
  }

  @Test("MFA TOTPエンドポイントでトークン用途と有効期限を検証する")
  func mfaTOTPRejectsWrongPurposeAndExpiredTokens() async throws {
    try await withMigrationApp { app in
      let user = try await createUser(on: app)
      let userID = try user.requireID()
      let (_, key) = try await createTOTP(on: app, for: userID)
      let authenticator = Authentication::TOTP(key: SymmetricKey(data: key), digest: .sha256, digits: .six, interval: 30)
      let code = authenticator.generate(time: .now)
      let expiredAt = Date.now.addingTimeInterval(-6 * 60)
      let signInToken = try await generateMFAToken(app, for: userID)
      let reauthToken = try await generateMFAToken(app, for: userID, reauth: true)
      let expiredSignInToken = try await generateMFAToken(app, for: userID, issuedAt: expiredAt)
      let expiredReauthToken = try await generateMFAToken(app, for: userID, issuedAt: expiredAt, reauth: true)
      var headers = HTTPHeaders()
      headers.bearerAuthorization = .init(token: try await generateAccessToken(app, for: userID))

      for path in ["v1/users/sign-in/totp/", "v1/users/sessions/totp/"] {
        for token in [reauthToken, expiredSignInToken, "invalid"] {
          try await app.testing().test(
            .POST,
            path,
            beforeRequest: { request in
              try request.content.encode(MFAToken(mfaToken: token, code: code))
            },
            afterResponse: { response in
              #expect(response.status == .badRequest)
              let reason = try response.content.get(String.self, at: "reason")
              #expect(reason == "invalid_mfa_token")
            },
          )
        }
      }

      for token in [signInToken, expiredReauthToken] {
        try await app.testing().test(
          .POST,
          "v1/users/reauth/totp/",
          headers: headers,
          beforeRequest: { request in
            try request.content.encode(MFAToken(mfaToken: token, code: code))
          },
          afterResponse: { response in
            #expect(response.status == .badRequest)
          },
        )
      }
    }
  }

  @Test("不正なTOTPコードでサインインと再認証を拒否する")
  func mfaTOTPRejectsInvalidCode() async throws {
    try await withMigrationApp { app in
      let user = try await createUser(on: app)
      let userID = try user.requireID()
      let (_, key) = try await createTOTP(on: app, for: userID)
      let invalidCode = try invalidTOTPCode(for: key)
      let signInToken = try await generateMFAToken(app, for: userID)
      let reauthToken = try await generateMFAToken(app, for: userID, reauth: true)
      var headers = HTTPHeaders()
      headers.bearerAuthorization = .init(token: try await generateAccessToken(app, for: userID))

      try await app.testing().test(
        .POST,
        "v1/users/sign-in/totp/",
        beforeRequest: { request in
          try request.content.encode(MFAToken(mfaToken: signInToken, code: invalidCode))
        },
        afterResponse: { response in
          #expect(response.status == .badRequest)
        },
      )

      try await app.testing().test(
        .POST,
        "v1/users/reauth/totp/",
        headers: headers,
        beforeRequest: { request in
          try request.content.encode(MFAToken(mfaToken: reauthToken, code: invalidCode))
        },
        afterResponse: { response in
          #expect(response.status == .badRequest)
        },
      )
    }
  }

  @Test("Refresh access token")
  func testRefreshAccessToken() async throws {
    let result = try Argon2Swift.hashPasswordString(password: "very_secret_password", salt: .newSalt(length: 32))
    let dto = UserDTO(username: "nnsnodnb", password: result.encodedString())

    try await withMigrationApp { app in
      let user = dto.toModel()
      try await user.save(on: app.db)

      let authTime = Date(timeIntervalSince1970: Date.now.timeIntervalSince1970.rounded(.down))
      var tokens: Tokens?

      try await app.testing().test(
        .POST,
        "v1/users/refresh/",
        beforeRequest: { request in
          let payload = JWTPayload.generateRefreshToken(authTime: authTime, userID: try user.requireID())
          let refreshToken = try await app.jwt.keys.sign(payload)
          let body = RefreshToken(refresh: refreshToken)
          try request.content.encode(body)
        },
        afterResponse: { response in
          #expect(response.status == .ok)
          let actual = try response.content.decode(Tokens.self)
          tokens = actual
          #expect(!actual.refreshToken.isEmpty)
          #expect(!actual.accessToken.isEmpty)
        },
      )

      let unwrappedTokens = try #require(tokens)
      let userID = try user.requireID()

      let refreshTokenPayload = try await app.jwt.keys.verify(unwrappedTokens.refreshToken, as: JWTPayload.self)
      #expect(refreshTokenPayload.subject.value == userID.uuidString)
      #expect(refreshTokenPayload.audience.value == ["training-api"])
      #expect(refreshTokenPayload.expiration.value > Date.now)
      #expect(refreshTokenPayload.issuedAt.value < Date.now)
      #expect(refreshTokenPayload.authTime.value == authTime)
      #expect(refreshTokenPayload.userID == userID)
      #expect(refreshTokenPayload.tokenType.value == "refresh")

      let accessTokenPayload = try await app.jwt.keys.verify(unwrappedTokens.accessToken, as: JWTPayload.self)
      #expect(accessTokenPayload.subject.value == userID.uuidString)
      #expect(accessTokenPayload.audience.value == ["training-api"])
      #expect(accessTokenPayload.expiration.value > Date.now)
      #expect(accessTokenPayload.issuedAt.value < Date.now)
      #expect(accessTokenPayload.authTime.value == authTime)
      #expect(accessTokenPayload.userID == userID)
      #expect(accessTokenPayload.tokenType.value == "access")
    }
  }

  @Test("不正なリフレッシュトークンを拒否する")
  func refreshInvalidToken() async throws {
    try await withMigrationApp { app in
      let accessToken = try await app.jwt.keys.sign(
        JWTPayload.generateAccessToken(authTime: .now, userID: UUID()),
      )
      let expiredAt = Date.now.addingTimeInterval(-8 * 24 * 60 * 60)
      let expiredRefreshToken = try await app.jwt.keys.sign(
        JWTPayload.generateRefreshToken(issuedAt: expiredAt, authTime: expiredAt, userID: UUID()),
      )

      for token in ["not-a-jwt", accessToken, expiredRefreshToken] {
        try await app.testing().test(
          .POST,
          "v1/users/refresh/",
          beforeRequest: { request in
            try request.content.encode(RefreshToken(refresh: token))
          },
          afterResponse: { response in
            #expect(response.status == .badRequest)
          },
        )
      }
    }
  }

  @Test("削除済みユーザーのリフレッシュトークンはNot Foundを返す")
  func refreshUserNotFound() async throws {
    try await withMigrationApp { app in
      let payload = JWTPayload.generateRefreshToken(authTime: .now, userID: UUID())
      let refreshToken = try await app.jwt.keys.sign(payload)

      try await app.testing().test(
        .POST,
        "v1/users/refresh/",
        beforeRequest: { request in
          try request.content.encode(RefreshToken(refresh: refreshToken))
        },
        afterResponse: { response in
          #expect(response.status == .notFound)
        },
      )
    }
  }

  @Test("パスワード再認証に成功する")
  func reauthWithPassword() async throws {
    try await withMigrationApp { app in
      let user = try await createUser(on: app)
      let accessToken = try await generateAccessToken(app, for: user.requireID())
      var headers = HTTPHeaders()
      headers.bearerAuthorization = .init(token: accessToken)

      try await app.testing().test(
        .POST,
        "v1/users/reauth/",
        headers: headers,
        beforeRequest: { request in
          try request.content.encode(UserDTO.PasswordInput(password: "very_secret_password"))
        },
        afterResponse: { response in
          #expect(response.status == .ok)
          let actual = try response.content.decode(Tokens.self)
          let payload = try await app.jwt.keys.verify(actual.accessToken, as: JWTPayload.self)
          #expect(payload.userID == user.id)
          #expect(payload.authTime.value > Date.now.addingTimeInterval(-5))
        },
      )
    }
  }

  @Test("パスワード再認証に失敗する")
  func reauthWithWrongPassword() async throws {
    try await withMigrationApp { app in
      let user = try await createUser(on: app)
      let accessToken = try await generateAccessToken(app, for: user.requireID())
      var headers = HTTPHeaders()
      headers.bearerAuthorization = .init(token: accessToken)

      try await app.testing().test(
        .POST,
        "v1/users/reauth/",
        headers: headers,
        beforeRequest: { request in
          try request.content.encode(UserDTO.PasswordInput(password: "wrong_password"))
        },
        afterResponse: { response in
          #expect(response.status == .badRequest)
        },
      )
    }
  }

  @Test("有効なTOTP設定があればパスワード再認証後にMFAを要求する")
  func reauthRequiresTOTP() async throws {
    try await withMigrationApp { app in
      let user = try await createUser(on: app)
      let userID = try user.requireID()
      _ = try await createTOTP(on: app, for: userID)
      let accessToken = try await generateAccessToken(app, for: userID)
      var headers = HTTPHeaders()
      headers.bearerAuthorization = .init(token: accessToken)
      var mfaToken: String?

      try await app.testing().test(
        .POST,
        "v1/users/reauth/",
        headers: headers,
        beforeRequest: { request in
          try request.content.encode(UserDTO.PasswordInput(password: "very_secret_password"))
        },
        afterResponse: { response in
          #expect(response.status == .unauthorized)
          mfaToken = try response.content.decode(MFARequiredErrorResponse.self).mfaToken
        },
      )

      let payload = try await app.jwt.keys.verify(try #require(mfaToken), as: JWTPayload.self)
      #expect(payload.userID == userID)
      #expect(payload.tokenType.value == "reauth_mfa")
    }
  }

  @Test("有効なMFAトークンとTOTPコードで再認証する")
  func reauthTOTP() async throws {
    try await withMigrationApp { app in
      let user = try await createUser(on: app)
      let userID = try user.requireID()
      let (_, key) = try await createTOTP(on: app, for: userID)
      let previousAuthTime = Date.now.addingTimeInterval(-15 * 60)
      let mfaToken = try await generateMFAToken(app, for: userID, authTime: previousAuthTime, reauth: true)
      let authenticator = Authentication::TOTP(key: SymmetricKey(data: key), digest: .sha256, digits: .six, interval: 30)
      let code = authenticator.generate(time: .now)
      var headers = HTTPHeaders()
      headers.bearerAuthorization = .init(token: try await generateAccessToken(app, for: userID))

      try await app.testing().test(
        .POST,
        "v1/users/reauth/totp/",
        headers: headers,
        beforeRequest: { request in
          try request.content.encode(MFAToken(mfaToken: mfaToken, code: code))
        },
        afterResponse: { response in
          #expect(response.status == .ok)
          let tokens = try response.content.decode(Tokens.self)
          let payload = try await app.jwt.keys.verify(tokens.accessToken, as: JWTPayload.self)
          #expect(payload.userID == userID)
          #expect(payload.authTime.value > previousAuthTime)
        },
      )
    }
  }

  @Test("有効なリカバリーコードでサインインし、コードを使用済みにする")
  func signInRecoveryCodeConsumesCode() async throws {
    try await withMigrationApp { app in
      let user = try await createUser(on: app)
      let userID = try user.requireID()
      _ = try await createTOTP(on: app, for: userID)
      let previousAuthTime = Date.now.addingTimeInterval(-15 * 60)
      let code = "ABCD-EFGH-JKLM"
      let recoveryCode = RecoveryCode(code: RecoveryCode.hashed(code), userID: userID)
      try await recoveryCode.save(on: app.db)
      let mfaToken = try await generateMFAToken(app, for: userID, authTime: previousAuthTime)

      try await app.testing().test(
        .POST,
        "v1/users/sign-in/recovery-code/",
        beforeRequest: { request in
          try request.content.encode(MFAToken(mfaToken: mfaToken, code: code))
        },
        afterResponse: { response in
          #expect(response.status == .ok)
          let tokens = try response.content.decode(Tokens.self)
          let payload = try await app.jwt.keys.verify(tokens.accessToken, as: JWTPayload.self)
          #expect(payload.userID == userID)
          #expect(payload.authTime.value > previousAuthTime)
        },
      )

      #expect(try await RecoveryCode.query(on: app.db).filter(\.$deleted == nil).all().isEmpty)

      try await app.testing().test(
        .POST,
        "v1/users/sign-in/recovery-code/",
        beforeRequest: { request in
          try request.content.encode(MFAToken(mfaToken: mfaToken, code: code))
        },
        afterResponse: { response in
          #expect(response.status == .badRequest)
        },
      )
    }
  }

  @Test("有効なリカバリーコードで再認証し、コードを使用済みにする")
  func reauthRecoveryCodeConsumesCode() async throws {
    try await withMigrationApp { app in
      let user = try await createUser(on: app)
      let userID = try user.requireID()
      _ = try await createTOTP(on: app, for: userID)
      let previousAuthTime = Date.now.addingTimeInterval(-15 * 60)
      let code = "ABCD-EFGH-JKLM"
      let recoveryCode = RecoveryCode(code: RecoveryCode.hashed(code), userID: userID)
      try await recoveryCode.save(on: app.db)
      let accessToken = try await generateAccessToken(app, for: userID)
      var headers = HTTPHeaders()
      headers.bearerAuthorization = .init(token: accessToken)
      let mfaToken = try await generateMFAToken(app, for: userID, authTime: previousAuthTime, reauth: true)

      try await app.testing().test(
        .POST,
        "v1/users/reauth/recovery-code/",
        headers: headers,
        beforeRequest: { request in
          try request.content.encode(MFAToken(mfaToken: mfaToken, code: code))
        },
        afterResponse: { response in
          #expect(response.status == .ok)
          let tokens = try response.content.decode(Tokens.self)
          let payload = try await app.jwt.keys.verify(tokens.accessToken, as: JWTPayload.self)
          #expect(payload.userID == userID)
          #expect(payload.authTime.value > previousAuthTime)
        },
      )

      #expect(try await RecoveryCode.query(on: app.db).filter(\.$deleted == nil).all().isEmpty)

      try await app.testing().test(
        .POST,
        "v1/users/reauth/recovery-code/",
        headers: headers,
        beforeRequest: { request in
          try request.content.encode(MFAToken(mfaToken: mfaToken, code: code))
        },
        afterResponse: { response in
          #expect(response.status == .badRequest)
        },
      )
    }
  }

  @Test("リカバリーコードMFAエンドポイントでトークン用途と有効期限を検証する")
  func recoveryCodeMFARejectsWrongPurposeAndExpiredTokens() async throws {
    try await withMigrationApp { app in
      let user = try await createUser(on: app)
      let userID = try user.requireID()
      _ = try await createTOTP(on: app, for: userID)
      let code = "ABCD-EFGH-JKLM"
      let recoveryCode = RecoveryCode(code: RecoveryCode.hashed(code), userID: userID)
      try await recoveryCode.save(on: app.db)

      let expiredAt = Date.now.addingTimeInterval(-6 * 60)
      let signInToken = try await generateMFAToken(app, for: userID)
      let reauthToken = try await generateMFAToken(app, for: userID, reauth: true)
      let expiredSignInToken = try await generateMFAToken(app, for: userID, issuedAt: expiredAt)
      let expiredReauthToken = try await generateMFAToken(app, for: userID, issuedAt: expiredAt, reauth: true)
      var headers = HTTPHeaders()
      headers.bearerAuthorization = .init(token: try await generateAccessToken(app, for: userID))

      for path in ["v1/users/sign-in/recovery-code/", "v1/users/sessions/recovery-code/"] {
        for token in [reauthToken, expiredSignInToken, "invalid"] {
          try await app.testing().test(
            .POST,
            path,
            beforeRequest: { request in
              try request.content.encode(MFAToken(mfaToken: token, code: code))
            },
            afterResponse: { response in
              #expect(response.status == .badRequest)
              let reason = try response.content.get(String.self, at: "reason")
              #expect(reason == "invalid_mfa_token")
            },
          )
        }
      }

      for token in [signInToken, expiredReauthToken] {
        try await app.testing().test(
          .POST,
          "v1/users/reauth/recovery-code/",
          headers: headers,
          beforeRequest: { request in
            try request.content.encode(MFAToken(mfaToken: token, code: code))
          },
          afterResponse: { response in
            #expect(response.status == .badRequest)
          },
        )
      }

      #expect(try await RecoveryCode.query(on: app.db).filter(\.$deleted == nil).all().count == 1)
    }
  }

  @Test("他ユーザーに属するリカバリーコードではサインインできない")
  func signInRecoveryCodeCannotBeUsedByAnotherUser() async throws {
    try await withMigrationApp { app in
      let user = try await createUser(on: app)
      let otherUser = try await createUser(on: app, username: "other")
      let userID = try user.requireID()
      let otherUserID = try otherUser.requireID()
      _ = try await createTOTP(on: app, for: userID)
      let code = "ABCD-EFGH-JKLM"
      let recoveryCode = RecoveryCode(code: RecoveryCode.hashed(code), userID: otherUserID)
      try await recoveryCode.save(on: app.db)
      let mfaToken = try await generateMFAToken(app, for: userID)

      try await app.testing().test(
        .POST,
        "v1/users/sign-in/recovery-code/",
        beforeRequest: { request in
          try request.content.encode(MFAToken(mfaToken: mfaToken, code: code))
        },
        afterResponse: { response in
          #expect(response.status == .badRequest)
        },
      )

      #expect(try await RecoveryCode.query(on: app.db).filter(\.$deleted == nil).all().count == 1)
    }
  }

  @Test("有効なTOTPがないユーザーはリカバリーコードでサインイン・再認証できない")
  func recoveryCodeMFARequiresRegisteredTOTP() async throws {
    try await withMigrationApp { app in
      let user = try await createUser(on: app)
      let userID = try user.requireID()
      let code = "ABCD-EFGH-JKLM"
      let signInToken = try await generateMFAToken(app, for: userID)
      let reauthToken = try await generateMFAToken(app, for: userID, reauth: true)
      var headers = HTTPHeaders()
      headers.bearerAuthorization = .init(token: try await generateAccessToken(app, for: userID))

      try await app.testing().test(
        .POST,
        "v1/users/sign-in/recovery-code/",
        beforeRequest: { request in
          try request.content.encode(MFAToken(mfaToken: signInToken, code: code))
        },
        afterResponse: { response in
          #expect(response.status == .conflict)
        },
      )

      try await app.testing().test(
        .POST,
        "v1/users/reauth/recovery-code/",
        headers: headers,
        beforeRequest: { request in
          try request.content.encode(MFAToken(mfaToken: reauthToken, code: code))
        },
        afterResponse: { response in
          #expect(response.status == .conflict)
        },
      )
    }
  }

  @Test("他ユーザーに属するリカバリーコードでは再認証できない")
  func reauthRecoveryCodeCannotBeUsedByAnotherUser() async throws {
    try await withMigrationApp { app in
      let user = try await createUser(on: app)
      let otherUser = try await createUser(on: app, username: "other")
      let userID = try user.requireID()
      let otherUserID = try otherUser.requireID()
      _ = try await createTOTP(on: app, for: userID)
      let code = "ABCD-EFGH-JKLM"
      let recoveryCode = RecoveryCode(code: RecoveryCode.hashed(code), userID: otherUserID)
      try await recoveryCode.save(on: app.db)
      let mfaToken = try await generateMFAToken(app, for: userID, reauth: true)
      var headers = HTTPHeaders()
      headers.bearerAuthorization = .init(token: try await generateAccessToken(app, for: userID))

      try await app.testing().test(
        .POST,
        "v1/users/reauth/recovery-code/",
        headers: headers,
        beforeRequest: { request in
          try request.content.encode(MFAToken(mfaToken: mfaToken, code: code))
        },
        afterResponse: { response in
          #expect(response.status == .badRequest)
        },
      )

      #expect(try await RecoveryCode.query(on: app.db).filter(\.$deleted == nil).all().count == 1)
    }
  }

  @Test("再認証用MFAエンドポイントはBearerトークンを要求する")
  func reauthMFARequiresBearerToken() async throws {
    try await withMigrationApp { app in
      let user = try await createUser(on: app)
      let userID = try user.requireID()
      let (_, key) = try await createTOTP(on: app, for: userID)
      let recoveryCode = RecoveryCode(code: RecoveryCode.hashed("ABCD-EFGH-JKLM"), userID: userID)
      try await recoveryCode.save(on: app.db)
      let totpAuthenticator = Authentication::TOTP(
        key: SymmetricKey(data: key),
        digest: .sha256,
        digits: .six,
        interval: 30,
      )
      let totpCode = totpAuthenticator.generate(time: .now)
      let mfaToken = try await generateMFAToken(app, for: userID, reauth: true)

      try await app.testing().test(
        .POST,
        "v1/users/reauth/totp/",
        beforeRequest: { request in
          try request.content.encode(MFAToken(mfaToken: mfaToken, code: totpCode))
        },
        afterResponse: { response in
          #expect(response.status == .unauthorized)
        },
      )

      try await app.testing().test(
        .POST,
        "v1/users/reauth/recovery-code/",
        beforeRequest: { request in
          try request.content.encode(MFAToken(mfaToken: mfaToken, code: "ABCD-EFGH-JKLM"))
        },
        afterResponse: { response in
          #expect(response.status == .unauthorized)
        },
      )
    }
  }

  @Test("BearerユーザーとMFAトークンのユーザーが異なる場合は再認証できない")
  func reauthMFARejectsDifferentBearerUser() async throws {
    try await withMigrationApp { app in
      let bearerUser = try await createUser(on: app)
      let mfaUser = try await createUser(on: app, username: "mfa-user")
      let bearerUserID = try bearerUser.requireID()
      let mfaUserID = try mfaUser.requireID()
      let (_, key) = try await createTOTP(on: app, for: mfaUserID)
      let code = "ABCD-EFGH-JKLM"
      let recoveryCode = RecoveryCode(code: RecoveryCode.hashed(code), userID: mfaUserID)
      try await recoveryCode.save(on: app.db)
      let mfaToken = try await generateMFAToken(app, for: mfaUserID, reauth: true)
      var headers = HTTPHeaders()
      headers.bearerAuthorization = .init(token: try await generateAccessToken(app, for: bearerUserID))
      let authenticator = Authentication::TOTP(key: SymmetricKey(data: key), digest: .sha256, digits: .six, interval: 30)
      let totpCode = authenticator.generate(time: .now)

      try await app.testing().test(
        .POST,
        "v1/users/reauth/totp/",
        headers: headers,
        beforeRequest: { request in
          try request.content.encode(MFAToken(mfaToken: mfaToken, code: totpCode))
        },
        afterResponse: { response in
          #expect(response.status == .unauthorized)
        },
      )

      try await app.testing().test(
        .POST,
        "v1/users/reauth/recovery-code/",
        headers: headers,
        beforeRequest: { request in
          try request.content.encode(MFAToken(mfaToken: mfaToken, code: code))
        },
        afterResponse: { response in
          #expect(response.status == .unauthorized)
        },
      )

      #expect(try await RecoveryCode.query(on: app.db).filter(\.$deleted == nil).all().count == 1)
    }
  }

  @Test("Delete user")
  func testDeleteUserMe() async throws {
    let result = try Argon2Swift.hashPasswordString(password: "very_secret_password", salt: .newSalt(length: 32))
    let dto = UserDTO(username: "nnsnodnb", password: result.encodedString())

    try await withMigrationApp { app in
      let user = dto.toModel()
      try await user.save(on: app.db)
      let userID = try user.requireID()
      _ = try await createTOTP(on: app, for: userID)
      let recoveryCode = RecoveryCode(code: RecoveryCode.hashed("ABCD-EFGH-JKLM"), userID: userID)
      try await recoveryCode.save(on: app.db)

      try await app.testing().test(
        .DELETE,
        "v1/users/me/",
        beforeRequest: { request in
          let payload = JWTPayload.generateAccessToken(authTime: .now, userID: userID)
          let accessToken = try await app.jwt.keys.sign(payload)
          request.headers.bearerAuthorization = .init(token: accessToken)
        },
        afterResponse: { response in
          #expect(response.status == .noContent)
          let actual = try await User.find(userID, on: app.db)
          #expect(actual == nil)
          #expect(try await TOTP.query(on: app.db).all().isEmpty)
          #expect(try await RecoveryCode.query(on: app.db).all().isEmpty)
        },
      )
    }
  }
}
