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
  /// セッションまたは Bearer トークンから認証時刻を取得します。
  ///
  /// セッションがある場合はセッションの `auth_time` を使用し、それ以外の場合は JWT を検証します。
  ///
  /// - Returns: 認証時刻。
  /// - Throws: セッションの認証時刻が存在しないか不正な場合、または JWT の検証に失敗した場合。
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
