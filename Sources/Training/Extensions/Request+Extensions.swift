//
//  Request+Extensions.swift
//  Training
//
//  Created by Yuya Oka on 2027/01/01.
//

import Foundation
import JWT
import Vapor

extension Request {
  func getAuthTime() async throws -> Date {
    if hasSession {
      guard let authTimeString = session.data["auth_time"],
            let authTime = TimeInterval(authTimeString) else {
        throw Abort(.internalServerError)
      }
      return Date(timeIntervalSince1970: authTime)
    } else {
      let payload: JWTPayload
      do {
        payload = try await jwt.verify(as: JWTPayload.self)
      } catch {
        throw Abort(.unauthorized)
      }
      return payload.authTime.value
    }
  }
}
