//
//  AuthTimeClaim.swift
//  Training
//
//  Created by Yuya Oka on 2026/12/26.
//

#if !canImport(Darwin)
public import FoundationEssentials
#else
public import Foundation
#endif
import JWTKit

struct AuthTimeClaim: JWTUnixEpochClaim, Equatable {
  // MARK: - Properties
  var value: Date
}
