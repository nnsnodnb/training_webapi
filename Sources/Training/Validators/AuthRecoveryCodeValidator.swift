//
//  AuthRecoveryCodeValidator.swift
//  Training
//
//  Created by Yuya Oka on 2026/12/29.
//

import Foundation
import Vapor

struct AuthRecoveryCodeValidator: Validatable {
  static func validations(_ validations: inout Validations) {
    let block = "[A-HJ-NP-Za-hj-np-z2-9]{4}"

    validations.add("mfa_token", as: String.self, is: !.empty, required: true)
    validations.add(
      "code",
      as: String.self,
      is: .pattern("^\(block)(-?\(block)){2}$"),
      required: true,
    )
  }
}
