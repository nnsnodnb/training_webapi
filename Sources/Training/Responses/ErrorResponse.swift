//
//  ErrorResponse.swift
//  Training
//
//  Created by Yuya Oka on 2026/08/12.
//

import Foundation
import Vapor

struct ErrorResponse: Content {
  // MARK: - Properties
  let error: Bool
  let reason: String

  // MARK: - Initialize
  init(reason: String) {
    self.error = true
    self.reason = reason
  }
}
