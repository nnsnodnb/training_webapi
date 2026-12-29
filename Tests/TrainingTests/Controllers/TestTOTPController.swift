//
//  TestTOTPController.swift
//  Training
//
//  Created by Yuya Oka on 2026/12/27.
//

import Authentication
import Crypto
import Fluent
import JWT
import Testing
@testable import Training
import VaporTesting

struct TestTOTPController {
  private func generateAccessToken(_ keys: JWTKeyCollection, authTime: Date?, for userID: User.IDValue) async throws -> String {
    let issuedAt = Date.now
    let authTime = authTime ?? issuedAt
    return try await keys.sign(JWTPayload.generateAccessToken(issuedAt: issuedAt, authTime: authTime, userID: userID))
  }

  @Test(
    "認証済みでTOTP設定がある状態でリクエストをする",
    arguments: [TOTP.State.enabled, TOTP.State.pending],
  )
  func getTOTPAuthorized(state: Training::TOTP.State) async throws {
    try await withMigrationApp { app in
      let user = User(username: "nnsnodnb", password: "very_secret_password")
      try await user.save(on: app.db)
      let userID = try user.requireID()
      let key = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
      let totp = TOTP(key: key, state: state, userID: userID, created: .init(), updated: .init())
      try await totp.save(on: app.db)

      var headers = HTTPHeaders()
      let accessToken = try await generateAccessToken(app.jwt.keys, authTime: .now, for: userID)
      headers.bearerAuthorization = .init(token: accessToken)

      try await app.testing().test(
        .GET,
        "v1/users/me/totp/",
        headers: headers,
        afterResponse: { response in
          #expect(response.status == .ok)
          let actual = try response.content.decode(TOTPDTO.Output.self)
          #expect(actual.uri == nil)
          #expect(actual.state == state)
          #expect(actual.user?.id == user.toOutputDTO().id)
        },
      )
    }
  }

  @Test("認証済みでTOTP設定がない状態でリクエストをする")
  func getNotHaveTOTPAuthorized() async throws {
    try await withMigrationApp { app in
      let user = User(username: "nnsnodnb", password: "very_secret_password")
      try await user.save(on: app.db)
      let userID = try user.requireID()

      var headers = HTTPHeaders()
      let accessToken = try await generateAccessToken(app.jwt.keys, authTime: .now, for: userID)
      headers.bearerAuthorization = .init(token: accessToken)

      try await app.testing().test(
        .GET,
        "v1/users/me/totp/",
        headers: headers,
        afterResponse: { response in
          #expect(response.status == .notFound)
        },
      )
    }
  }

  @Test("未認証状態でリクエストをする")
  func getUnauthorized() async throws {
    try await withMigrationApp { app in
      let user = User(username: "nnsnodnb", password: "very_secret_password")
      try await user.save(on: app.db)
      let userID = try user.requireID()
      let key = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
      let totp = TOTP(key: key, state: .enabled, userID: userID, created: .init(), updated: .init())
      try await totp.save(on: app.db)

      try await app.testing().test(
        .GET,
        "v1/users/me/totp/",
        afterResponse: { response in
          #expect(response.status == .unauthorized)
        },
      )
    }
  }

  @Test("認証済み状態でまだTOTP設定がない状態でリクエストをする")
  func createNotHaveTOTPAuthorized() async throws {
    try await withMigrationApp { app in
      let user = User(username: "nnsnodnb", password: "very_secret_password")
      try await user.save(on: app.db)
      let userID = try user.requireID()

      var headers = HTTPHeaders()
      let accessToken = try await generateAccessToken(app.jwt.keys, authTime: .now, for: userID)
      headers.bearerAuthorization = .init(token: accessToken)
      headers.add(name: "Host", value: "testserver")

      try await app.testing().test(
        .POST,
        "v1/users/me/totp/",
        headers: headers,
        afterResponse: { response in
          #expect(response.status == .created)
          let actual = try response.content.decode(TOTPDTO.Output.self)
          let actualURI = try #require(actual.uri)
          let urlComponents = try #require(URLComponents(string: actualURI))
          #expect(urlComponents.scheme == "otpauth")
          #expect(urlComponents.host == "totp")
          #expect(urlComponents.path == "/training-api:nnsnodnb@testserver")
          let queryItems = try #require(urlComponents.queryItems)
          #expect(queryItems.contains(where: { $0.name == "secret" }))
          #expect(queryItems.first(where: { $0.name == "issuer" })?.value == "training-api")
          #expect(queryItems.first(where: { $0.name == "algorithm" })?.value == "SHA256")
          #expect(queryItems.first(where: { $0.name == "digits" })?.value == "6")
          #expect(queryItems.first(where: { $0.name == "period" })?.value == "30")
        },
      )
    }
  }

  @Test("認証済み状態でHostヘッダーなしのTOTP設定作成をリクエストする")
  func createNotHaveHostHeader() async throws {
    try await withMigrationApp { app in
      let user = User(username: "nnsnodnb", password: "very_secret_password")
      try await user.save(on: app.db)
      let userID = try user.requireID()

      var headers = HTTPHeaders()
      let accessToken = try await generateAccessToken(app.jwt.keys, authTime: .now, for: userID)
      headers.bearerAuthorization = .init(token: accessToken)

      try await app.testing().test(
        .POST,
        "v1/users/me/totp/",
        headers: headers,
        afterResponse: { response in
          #expect(response.status == .badRequest)
        },
      )

      #expect(try await TOTP.query(on: app.db).all().isEmpty)
    }
  }

  @Test("認証済み状態でまだTOTP設定をしていないが認証から5分ぴったり経過してリクエストする")
  func createNotHaveTOTPAuthorizedOverFiveMinutes() async throws {
    try await withMigrationApp { app in
      let user = User(username: "nnsnodnb", password: "very_secret_password")
      try await user.save(on: app.db)
      let userID = try user.requireID()

      var headers = HTTPHeaders()
      let authTime = Date.now.addingTimeInterval(-5 * 60)
      let accessToken = try await generateAccessToken(app.jwt.keys, authTime: authTime, for: userID)
      headers.bearerAuthorization = .init(token: accessToken)
      headers.add(name: "Host", value: "testserver")

      try await app.testing().test(
        .POST,
        "v1/users/me/totp/",
        headers: headers,
        afterResponse: { response in
          #expect(response.status == .forbidden)
        },
      )

      #expect(try await TOTP.query(on: app.db).all().isEmpty)
    }
  }

  @Test(
    "認証済状態でTOTP設定済みの状態でリクエストをする",
    arguments: [TOTP.State.pending, TOTP.State.enabled],
  )
  func createHaveTOTPAuthorized(state: Training::TOTP.State) async throws {
    try await withMigrationApp { app in
      let user = User(username: "nnsnodnb", password: "very_secret_password")
      try await user.save(on: app.db)
      let userID = try user.requireID()
      let key = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
      let totp = TOTP(key: key, state: state, userID: userID, created: .init(), updated: .init())
      try await totp.save(on: app.db)

      var headers = HTTPHeaders()
      let accessToken = try await generateAccessToken(app.jwt.keys, authTime: .now, for: userID)
      headers.bearerAuthorization = .init(token: accessToken)
      headers.add(name: "Host", value: "testserver")

      try await app.testing().test(
        .POST,
        "v1/users/me/totp/",
        headers: headers,
        afterResponse: { response in
          #expect(response.status == .conflict)
        },
      )
    }
  }

  @Test("未認証状態でTOTP設定作成をリクエストする")
  func createUnauthorized() async throws {
    try await withMigrationApp { app in
      var headers = HTTPHeaders()
      headers.add(name: "Host", value: "testserver")

      try await app.testing().test(
        .POST,
        "v1/users/me/totp/",
        headers: headers,
        afterResponse: { response in
          #expect(response.status == .unauthorized)
        },
      )
      #expect(try await TOTP.query(on: app.db).all().isEmpty)
    }
  }

  @Test(
    "認証済みでTOTP設定があるユーザーが削除をリクエストする",
    arguments: [TOTP.State.enabled, TOTP.State.pending],
  )
  func deleteHaveTOTPAuthorized(state: Training::TOTP.State) async throws {
    try await withMigrationApp { app in
      let user = User(username: "nnsnodnb", password: "very_secret_password")
      try await user.save(on: app.db)
      let userID = try user.requireID()
      let key = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
      let totp = TOTP(key: key, state: state, userID: userID, created: .init(), updated: .init())
      try await totp.save(on: app.db)

      var headers = HTTPHeaders()
      let accessToken = try await generateAccessToken(app.jwt.keys, authTime: .now, for: userID)
      headers.bearerAuthorization = .init(token: accessToken)
      headers.add(name: "Host", value: "testserver")

      try await app.testing().test(
        .DELETE,
        "v1/users/me/totp/",
        headers: headers,
        afterResponse: { response in
          #expect(response.status == .noContent)
        },
      )

      #expect(try await TOTP.query(on: app.db).all().isEmpty)
    }
  }

  @Test(
    "認証済みでTOTP設定があるユーザーが認証から5分ぴったり経過してリクエストする",
    arguments: [TOTP.State.enabled, TOTP.State.pending],
  )
  func deleteHaveTOTPAuthorizedOverFiveMinutes(state: Training::TOTP.State) async throws {
    try await withMigrationApp { app in
      let user = User(username: "nnsnodnb", password: "very_secret_password")
      try await user.save(on: app.db)
      let userID = try user.requireID()
      let key = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
      let totp = TOTP(key: key, state: state, userID: userID, created: .init(), updated: .init())
      try await totp.save(on: app.db)

      var headers = HTTPHeaders()
      let authTime = Date.now.addingTimeInterval(-5 * 60)
      let accessToken = try await generateAccessToken(app.jwt.keys, authTime: authTime, for: userID)
      headers.bearerAuthorization = .init(token: accessToken)
      headers.add(name: "Host", value: "testserver")

      try await app.testing().test(
        .DELETE,
        "v1/users/me/totp/",
        headers: headers,
        afterResponse: { response in
          #expect(response.status == .forbidden)
        },
      )

      #expect(!(try await TOTP.query(on: app.db).all().isEmpty))
    }
  }

  @Test("認証済みでTOTP設定がないユーザーが削除をリクエストする")
  func deleteNotHaveTOTPAuthorized() async throws {
    try await withMigrationApp { app in
      let user = User(username: "nnsnodnb", password: "very_secret_password")
      try await user.save(on: app.db)
      let userID = try user.requireID()

      var headers = HTTPHeaders()
      let accessToken = try await generateAccessToken(app.jwt.keys, authTime: .now, for: userID)
      headers.bearerAuthorization = .init(token: accessToken)

      try await app.testing().test(
        .DELETE,
        "v1/users/me/totp/",
        headers: headers,
        afterResponse: { response in
          #expect(response.status == .notFound)
        },
      )
    }
  }

  @Test("未認証状態でTOTP設定の削除をリクエストする")
  func deleteUnauthorized() async throws {
    try await withMigrationApp { app in
      let user = User(username: "nnsnodnb", password: "very_secret_password")
      try await user.save(on: app.db)
      let userID = try user.requireID()
      let key = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
      let totp = TOTP(key: key, state: .enabled, userID: userID, created: .init(), updated: .init())
      try await totp.save(on: app.db)

      var headers = HTTPHeaders()
      headers.add(name: "Host", value: "testserver")

      try await app.testing().test(
        .DELETE,
        "v1/users/me/totp/",
        headers: headers,
        afterResponse: { response in
          #expect(response.status == .unauthorized)
        },
      )

      #expect(!(try await TOTP.query(on: app.db).all().isEmpty))
    }
  }

  @Test("認証済みで待機中のTOTP設定を確認リクエスト")
  func confirmStateIsPendingAuthorized() async throws {
    try await withMigrationApp { app in
      let user = User(username: "nnsnodnb", password: "very_secret_password")
      try await user.save(on: app.db)
      let userID = try user.requireID()
      let key = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
      let totp = TOTP(key: key, state: .pending, userID: userID, created: .init(), updated: .init())
      try await totp.save(on: app.db)

      var headers = HTTPHeaders()
      let accessToken = try await generateAccessToken(app.jwt.keys, authTime: .now, for: userID)
      headers.bearerAuthorization = .init(token: accessToken)
      headers.add(name: "Host", value: "testserver")

      var recoveryCodes: [String]?
      try await app.testing().test(
        .POST,
        "v1/users/me/totp/confirm/",
        headers: headers,
        beforeRequest: { request in
          let authenticator = Authentication::TOTP(key: SymmetricKey(data: key), digest: .sha256, digits: .six, interval: 30)
          let code = authenticator.generate(time: .now)
          let dto = TOTPDTO.Input(code: code)
          try request.content.encode(dto)
        },
        afterResponse: { response in
          #expect(response.status == .ok)
          let actual = try response.content.decode(ListResponse<String>.self)
          recoveryCodes = actual.items
          #expect(actual.items.count == 10)
          #expect(Set(actual.items).count == actual.items.count)
          #expect(actual.items.allSatisfy { $0.split(separator: "-").map(\.count) == [4, 4, 4] })
        },
      )

      let totpID = try totp.requireID()
      let actual = try #require(try await TOTP.find(totpID, on: app.db))
      #expect(actual.state == .enabled)

      let codes = try #require(recoveryCodes)
      let recoveryCodeModels = try await RecoveryCode.query(on: app.db).all()
      #expect(recoveryCodeModels.count == codes.count)
      #expect(Set(recoveryCodeModels.map(\.code)) == Set(codes.map(RecoveryCode.hashed)))
    }
  }

  @Test("認証済みでTOTP設定がない状態で確認リクエスト")
  func confirmNoTOTPAuthorized() async throws {
    try await withMigrationApp { app in
      let user = User(username: "nnsnodnb", password: "very_secret_password")
      try await user.save(on: app.db)
      let userID = try user.requireID()

      var headers = HTTPHeaders()
      let accessToken = try await generateAccessToken(app.jwt.keys, authTime: .now, for: userID)
      headers.bearerAuthorization = .init(token: accessToken)

      try await app.testing().test(
        .POST,
        "v1/users/me/totp/confirm/",
        headers: headers,
        beforeRequest: { request in
          try request.content.encode(TOTPDTO.Input(code: "123456"))
        },
        afterResponse: { response in
          #expect(response.status == .badRequest)
        },
      )

      #expect(try await RecoveryCode.query(on: app.db).all().isEmpty)
    }
  }

  @Test("認証済みで待機中のTOTPに不正なコードを送信")
  func confirmPendingTOTPWithInvalidCode() async throws {
    try await withMigrationApp { app in
      let user = User(username: "nnsnodnb", password: "very_secret_password")
      try await user.save(on: app.db)
      let userID = try user.requireID()
      let key = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
      let totp = TOTP(key: key, state: .pending, userID: userID)
      try await totp.save(on: app.db)

      var headers = HTTPHeaders()
      let accessToken = try await generateAccessToken(app.jwt.keys, authTime: .now, for: userID)
      headers.bearerAuthorization = .init(token: accessToken)

      let authenticator = Authentication::TOTP(key: SymmetricKey(data: key), digest: .sha256, digits: .six, interval: 30)
      let validCodes = authenticator.generate(time: .now, range: 1)
      let invalidCode = try #require(
        (0...999_999)
          .map { String(format: "%06d", $0) }
          .first { !validCodes.contains($0) },
      )

      try await app.testing().test(
        .POST,
        "v1/users/me/totp/confirm/",
        headers: headers,
        beforeRequest: { request in
          try request.content.encode(TOTPDTO.Input(code: invalidCode))
        },
        afterResponse: { response in
          #expect(response.status == .badRequest)
        },
      )

      let totpID = try totp.requireID()
      let actual = try #require(try await TOTP.find(totpID, on: app.db))
      #expect(actual.state == .pending)
      #expect(try await RecoveryCode.query(on: app.db).all().isEmpty)
    }
  }

  @Test("認証済みで有効のTOTP設定を確認リクエスト")
  func confirmStateIsEnabledAuthorized() async throws {
    try await withMigrationApp { app in
      let user = User(username: "nnsnodnb", password: "very_secret_password")
      try await user.save(on: app.db)
      let userID = try user.requireID()
      let key = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
      let totp = TOTP(key: key, state: .enabled, userID: userID, created: .init(), updated: .init())
      try await totp.save(on: app.db)

      var headers = HTTPHeaders()
      let accessToken = try await generateAccessToken(app.jwt.keys, authTime: .now, for: userID)
      headers.bearerAuthorization = .init(token: accessToken)
      headers.add(name: "Host", value: "testserver")

      try await app.testing().test(
        .POST,
        "v1/users/me/totp/confirm/",
        headers: headers,
        beforeRequest: { request in
          let authenticator = Authentication::TOTP(key: SymmetricKey(data: key), digest: .sha256, digits: .six, interval: 30)
          let code = authenticator.generate(time: .now)
          let dto = TOTPDTO.Input(code: code)
          try request.content.encode(dto)
        },
        afterResponse: { response in
          #expect(response.status == .badRequest)
        },
      )
    }
  }

  @Test("認証済みで待機中のTOTP設定を5分ぴったり経過後に確認リクエスト")
  func confirmStateIsPendingAuthorizedOverFiveMinutes() async throws {
    try await withMigrationApp { app in
      let user = User(username: "nnsnodnb", password: "very_secret_password")
      try await user.save(on: app.db)
      let userID = try user.requireID()
      let key = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
      let totp = TOTP(key: key, state: .pending, userID: userID)
      try await totp.save(on: app.db)
      // createdは自動的追加されるので上書きをする
      totp.created = Date.now.addingTimeInterval(-5 * 60)
      try await totp.save(on: app.db)

      var headers = HTTPHeaders()
      let accessToken = try await generateAccessToken(app.jwt.keys, authTime: .now, for: userID)
      headers.bearerAuthorization = .init(token: accessToken)
      headers.add(name: "Host", value: "testserver")

      try await app.testing().test(
        .POST,
        "v1/users/me/totp/confirm/",
        headers: headers,
        beforeRequest: { request in
          let authenticator = Authentication::TOTP(key: SymmetricKey(data: key), digest: .sha256, digits: .six, interval: 30)
          let code = authenticator.generate(time: .now)
          let dto = TOTPDTO.Input(code: code)
          try request.content.encode(dto)
        },
        afterResponse: { response in
          #expect(response.status == .badRequest)
        },
      )

      #expect(try await TOTP.find(totp.requireID(), on: app.db) == nil)
      #expect(try await RecoveryCode.query(on: app.db).all().isEmpty)
    }
  }

  @Test("未認証状態で待機中のTOTPがある状態で確認リクエスト")
  func confirmExistIsPendingTOTPUnauthorized() async throws {
    try await withMigrationApp { app in
      let user = User(username: "nnsnodnb", password: "very_secret_password")
      try await user.save(on: app.db)
      let userID = try user.requireID()
      let key = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
      let totp = TOTP(key: key, state: .pending, userID: userID)
      try await totp.save(on: app.db)

      var headers = HTTPHeaders()
      headers.add(name: "Host", value: "testserver")

      try await app.testing().test(
        .POST,
        "v1/users/me/totp/confirm/",
        headers: headers,
        beforeRequest: { request in
          let authenticator = Authentication::TOTP(key: SymmetricKey(data: key), digest: .sha256, digits: .six, interval: 30)
          let code = authenticator.generate(time: .now)
          let dto = TOTPDTO.Input(code: code)
          try request.content.encode(dto)
        },
        afterResponse: { response in
          #expect(response.status == .unauthorized)
        },
      )
    }
  }
}
