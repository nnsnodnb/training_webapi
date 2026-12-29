//
//  TestJWTBearerAuthenticator.swift
//  Training
//
//  Created by Yuya Oka on 2026/12/29.
//

import Fluent
import JWT
import Testing
@testable import Training
import Vapor
import VaporTesting
import VaporTestUtils

struct TestJWTBearerAuthenticator {
  @Test("Authorized")
  func callWithAccessToken() async throws {
    try await withMigrationApp { app in
      let user = User(username: "nnsnodnb", password: "very_secret_password")
      try await user.save(on: app.db)
      let userID = try user.requireID()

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
        },
      )
    }
  }

  @Test("Unauthorized")
  func callWithoutAuthorization() async throws {
    try await withMigrationApp { app in
      let user = User(username: "nnsnodnb", password: "very_secret_password")
      try await user.save(on: app.db)

      try await app.testing().test(
        .DELETE,
        "v1/users/me/",
        afterResponse: { response in
          #expect(response.status == .unauthorized)
        },
      )
    }
  }

  @Test("Authorize refreshToken")
  func callWithRefreshToken() async throws {
    try await withMigrationApp { app in
      let user = User(username: "nnsnodnb", password: "very_secret_password")
      try await user.save(on: app.db)
      let userID = try user.requireID()

      try await app.testing().test(
        .DELETE,
        "v1/users/me/",
        beforeRequest: { request in
          let payload = JWTPayload.generateRefreshToken(authTime: .now, userID: userID)
          let accessToken = try await app.jwt.keys.sign(payload)
          request.headers.bearerAuthorization = .init(token: accessToken)
        },
        afterResponse: { response in
          #expect(response.status == .unauthorized)
        },
      )
    }
  }

  @Test("Authorize signInMFA")
  func callWithSignInMFA() async throws {
    try await withMigrationApp { app in
      let user = User(username: "nnsnodnb", password: "very_secret_password")
      try await user.save(on: app.db)
      let userID = try user.requireID()

      try await app.testing().test(
        .DELETE,
        "v1/users/me/",
        beforeRequest: { request in
          let payload = JWTPayload.generateSignInMFAToken(authTime: .now, userID: userID)
          let accessToken = try await app.jwt.keys.sign(payload)
          request.headers.bearerAuthorization = .init(token: accessToken)
        },
        afterResponse: { response in
          #expect(response.status == .unauthorized)
        },
      )
    }
  }

  @Test("Authorize reauthMFAToken")
  func callWithReauthMFAToken() async throws {
    try await withMigrationApp { app in
      let user = User(username: "nnsnodnb", password: "very_secret_password")
      try await user.save(on: app.db)
      let userID = try user.requireID()

      try await app.testing().test(
        .DELETE,
        "v1/users/me/",
        beforeRequest: { request in
          let payload = JWTPayload.generateReauthMFAToken(authTime: .now, userID: userID)
          let accessToken = try await app.jwt.keys.sign(payload)
          request.headers.bearerAuthorization = .init(token: accessToken)
        },
        afterResponse: { response in
          #expect(response.status == .unauthorized)
        },
      )
    }
  }
}
