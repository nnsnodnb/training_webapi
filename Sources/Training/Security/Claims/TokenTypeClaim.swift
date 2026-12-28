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
  var isSignInMFAToken: Bool {
    value == "sign_in_mfa"
  }
  var isReauthMFAToken: Bool {
    value == "reauth_mfa"
  }

  func verifyTokenType() throws {
    guard Set(["access", "refresh", "sign_in_mfa", "reauth_mfa"]).contains(value) else {
      throw JWTError.claimVerificationFailure(failedClaim: self, reason: "invalid")
    }
  }
}
