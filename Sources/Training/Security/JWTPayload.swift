//
//  JWTPayload.swift
//  Training
//
//  Created by Yuya Oka on 2026/08/12.
//

import Foundation
import JWTKit

struct JWTPayload: JWTKit::JWTPayload {
  // MARK: - CodingKeys
  enum CodingKeys: String, CodingKey {
    case subject = "sub"
    case audience = "aud"
    case expiration = "exp"
    case issuedAt = "iat"
    case authTime = "auth_time"
    case userID
    case tokenType = "token_type"
  }

  // MARK: - Properties
  var subject: SubjectClaim
  var audience: AudienceClaim
  var expiration: ExpirationClaim
  var issuedAt: IssuedAtClaim
  var authTime: AuthTimeClaim
  var userID: UUID
  var tokenType: TokenTypeClaim

  static func generateAccessToken(issuedAt: Date = .now, authTime: Date, userID: UUID) -> Self {
    let expiration = issuedAt.addingTimeInterval(60 * 60) // 1 hour
    return .init(
      subject: .init(value: userID.uuidString),
      audience: .init(value: ["training-api"]),
      expiration: .init(value: expiration),
      issuedAt: .init(value: issuedAt),
      authTime: .init(value: authTime),
      userID: userID,
      tokenType: .init(value: "access"),
    )
  }

  static func generateRefreshToken(issuedAt: Date = .now, authTime: Date, userID: UUID) -> Self {
    let expiration = issuedAt.addingTimeInterval(60 * 60 * 24 * 7) // 1 week
    return .init(
      subject: .init(value: userID.uuidString),
      audience: .init(value: ["training-api"]),
      expiration: .init(value: expiration),
      issuedAt: .init(value: issuedAt),
      authTime: .init(value: authTime),
      userID: userID,
      tokenType: .init(value: "refresh"),
    )
  }

  static func generateSignInMFAToken(issuedAt: Date = .now, authTime: Date, userID: UUID) -> Self {
    let expiration = issuedAt.addingTimeInterval(5 * 60) // 5 minutes
    return .init(
      subject: .init(value: userID.uuidString),
      audience: .init(value: ["training-api"]),
      expiration: .init(value: expiration),
      issuedAt: .init(value: issuedAt),
      authTime: .init(value: authTime),
      userID: userID,
      tokenType: .init(value: "sign_in_mfa"),
    )
  }

  static func generateReauthMFAToken(issuedAt: Date = .now, authTime: Date, userID: UUID) -> Self {
    let expiration = issuedAt.addingTimeInterval(5 * 60) // 5 minutes
    return .init(
      subject: .init(value: userID.uuidString),
      audience: .init(value: ["training-api"]),
      expiration: .init(value: expiration),
      issuedAt: .init(value: issuedAt),
      authTime: .init(value: authTime),
      userID: userID,
      tokenType: .init(value: "reauth_mfa"),
    )
  }

  func verify(using algorithm: some JWTAlgorithm) async throws {
    if subject.value != userID.uuidString {
      throw JWTError.claimVerificationFailure(failedClaim: subject, reason: "invalid")
    }
    if audience.value != ["training-api"] {
      throw JWTError.claimVerificationFailure(failedClaim: audience, reason: "invalid")
    }
    try expiration.verifyNotExpired()
    if issuedAt.value > Date.now {
      throw JWTError.claimVerificationFailure(failedClaim: issuedAt, reason: "invalid")
    }
    try tokenType.verifyTokenType()
  }
}
