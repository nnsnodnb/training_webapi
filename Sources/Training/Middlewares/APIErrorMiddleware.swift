//
//  APIErrorMiddleware.swift
//  Training
//
//  Created by Yuya Oka on 2026/12/31.
//

import Foundation
import Vapor

struct APIErrorMiddleware: AsyncMiddleware {
  func respond(to request: Request, chainingTo next: any AsyncResponder) async throws -> Response {
    do {
      return try await next.respond(to: request)
    } catch let error as APIError {
      let response = Response(status: error.status)
      try response.content.encode(error.content, as: .json)
      return response
    }
  }
}
