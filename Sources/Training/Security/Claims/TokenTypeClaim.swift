//
//  TokenTypeClaim.swift
//  Training
//
//  Created by Yuya Oka on 2026/12/26.
//

#if !canImport(Darwin)
import FoundationEssentials
#else
import Foundation
#endif
import JWTKit

struct TokenTypeClaim: JWTClaim, Equatable, ExpressibleByStringLiteral {
  // MARK: - Properties
  var value: String

  var isAccessToken: Bool {
    value == "access"
  }
  var isRefreshToken: Bool {
    value == "refresh"
  }

  func verifyTokenType() throws {
    if value != "access" && value != "refresh" {
      throw JWTError.claimVerificationFailure(failedClaim: self, reason: "invalid")
    }
  }
}
