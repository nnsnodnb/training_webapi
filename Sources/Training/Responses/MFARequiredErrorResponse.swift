//
//  MFARequiredErrorResponse.swift
//  Training
//
//  Created by Yuya Oka on 2026/12/27.
//

import Foundation
import Vapor

struct MFARequiredErrorResponse: Content {
  // MARK: - CodingKeys
  private enum CodingKeys: String, CodingKey {
    case error
    case reason
    case mfaToken = "mfa_token"
  }

  // MARK: - Properties
  let error = true
  let reason = "mfa_required"
  let mfaToken: String
}
