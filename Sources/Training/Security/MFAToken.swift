//
//  MFAToken.swift
//  Training
//
//  Created by Yuya Oka on 2026/12/27.
//

import Foundation
import Vapor

struct MFAToken: Content {
  // MARK: - CodingKeys
  private enum CodingKeys: String, CodingKey {
    case mfaToken = "mfa_token"
    case code
  }

  // MARK: - Properties
  let mfaToken: String
  let code: String
}
