//
//  CSRFMiddleware.swift
//  Training
//
//  Created by Yuya Oka on 2026/12/31.
//

import Foundation
import Vapor

struct CSRFMiddleware: AsyncMiddleware {
  func respond(to request: Request, chainingTo next: any AsyncResponder) async throws -> Response {
    let safe: [HTTPMethod] = [.GET, .HEAD, .OPTIONS]
    if !safe.contains(request.method),
       request.hasSession,
       request.session.authenticated(UserDTO.self) != nil {
      guard let expected = request.session.data["csrf_token"],
            request.headers.first(name: "X-CSRF-Token") == expected else {
        throw Abort(.forbidden, reason: "invalid_csrf_token")
      }
    }
    return try await next.respond(to: request)
  }
}
