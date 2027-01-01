//
//  TestUserSessionAuthenticator.swift
//  Training
//

import Fluent
import JWT
import Testing
@testable import Training
import Vapor
import VaporTesting

struct TestUserSessionAuthenticator {
  private struct SessionContext {
    let session: HTTPCookies.Value
    let csrf: HTTPCookies.Value
    let userID: UUID
  }

  private func createSession(on app: Application, username: String) async throws -> SessionContext {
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
    let user = try #require(
      // swiftlint:disable:next first_where
      try await User.query(on: app.db).filter(\.$username == username).first(),
    )
    return try SessionContext(session: #require(session), csrf: #require(csrf), userID: user.requireID())
  }

  private func sessionHeaders(session: HTTPCookies.Value, csrf: HTTPCookies.Value) -> HTTPHeaders {
    var headers = HTTPHeaders()
    headers.cookie = ["vapor-session": session, "csrf-token": csrf]
    headers.add(name: "X-CSRF-Token", value: csrf.string)
    return headers
  }

  @Test("有効なセッションのユーザーを認証する")
  func authenticatesSessionUser() async throws {
    try await withMigrationApp { app in
      let first = try await createSession(on: app, username: "first-user")
      let second = try await createSession(on: app, username: "second-user")

      try await app.testing().test(
        .DELETE,
        "v1/users/me/",
        headers: sessionHeaders(session: first.session, csrf: first.csrf),
      ) { response in
        #expect(response.status == .noContent)
      }

      #expect(try await User.find(first.userID, on: app.db) == nil)
      #expect(try await User.find(second.userID, on: app.db) != nil)
    }
  }

  @Test("セッションがないか無効な場合は認証しない")
  func rejectsMissingOrInvalidSession() async throws {
    try await withMigrationApp { app in
      let cookies = try await createSession(on: app, username: "session-user")
      try await app.testing().test(.DELETE, "v1/users/me/") { response in
        #expect(response.status == .unauthorized)
      }

      var headers = HTTPHeaders()
      headers.cookie = ["vapor-session": "invalid-session"]
      try await app.testing().test(.DELETE, "v1/users/me/", headers: headers) { response in
        #expect(response.status == .unauthorized)
      }
      #expect(try await User.find(cookies.userID, on: app.db) != nil)
    }
  }

  @Test("セッションのユーザーが削除済みの場合は認証しない")
  func rejectsSessionForDeletedUser() async throws {
    try await withMigrationApp { app in
      let cookies = try await createSession(on: app, username: "deleted-user")
      let other = try await createSession(on: app, username: "other-user")
      let user = try #require(try await User.find(cookies.userID, on: app.db))
      try await user.delete(on: app.db)

      try await app.testing().test(
        .DELETE,
        "v1/users/me/",
        headers: sessionHeaders(session: cookies.session, csrf: cookies.csrf),
      ) { response in
        #expect(response.status == .unauthorized)
      }
      #expect(try await User.find(other.userID, on: app.db) != nil)
    }
  }

  @Test("セッションを使うユーザー削除はCSRFトークンを要求する")
  func rejectsSessionWithoutCSRFToken() async throws {
    try await withMigrationApp { app in
      let cookies = try await createSession(on: app, username: "session-user")
      var headers = HTTPHeaders()
      headers.cookie = ["vapor-session": cookies.session]

      try await app.testing().test(.DELETE, "v1/users/me/", headers: headers) { response in
        #expect(response.status == .forbidden)
      }
      #expect(try await User.find(cookies.userID, on: app.db) != nil)
    }
  }

  @Test("Bearerトークンがあってもセッションのユーザーを優先する")
  func sessionUserTakesPrecedenceOverBearerUser() async throws {
    try await withMigrationApp { app in
      let sessionUser = try await createSession(on: app, username: "session-user")
      let bearerUser = try await createSession(on: app, username: "bearer-user")
      let token = try await app.jwt.keys.sign(
        JWTPayload.generateAccessToken(authTime: .now, userID: bearerUser.userID),
      )
      var headers = sessionHeaders(session: sessionUser.session, csrf: sessionUser.csrf)
      headers.bearerAuthorization = .init(token: token)

      try await app.testing().test(.DELETE, "v1/users/me/", headers: headers) { response in
        #expect(response.status == .noContent)
      }
      #expect(try await User.find(sessionUser.userID, on: app.db) == nil)
      #expect(try await User.find(bearerUser.userID, on: app.db) != nil)
    }
  }
}
