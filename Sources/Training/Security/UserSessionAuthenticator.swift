//
//  UserSessionAuthenticator.swift
//  Training
//
//  Created by Yuya Oka on 2026/12/31.
//

import Fluent
import Foundation
import Vapor

struct UserSessionAuthenticator: AsyncSessionAuthenticator {
  typealias User = UserDTO

  func authenticate(sessionID: UserDTO.SessionID, for request: Request) async throws {
    // swiftlint:disable:next first_where
    if let model = try await Training::User.query(on: request.db)
      .filter(\.$username == sessionID)
      .first() {
      request.auth.login(model.toDTO())
    }
  }
}
