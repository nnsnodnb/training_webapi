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
  var isMFAToken: Bool {
    value == "mfa"
  }

  func verifyTokenType() throws {
    guard Set(["access", "refresh", "mfa"]).contains(value) else {
      throw JWTError.claimVerificationFailure(failedClaim: self, reason: "invalid")
    }
  }
}
