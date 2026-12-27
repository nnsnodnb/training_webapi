//
//  SignInTOTPValidator.swift
//  Training
//
//  Created by Yuya Oka on 2026/12/27.
//

import Foundation
import Vapor

struct SignInTOTPValidator: Validatable {
  static func validations(_ validations: inout Validations) {
    validations.add("mfa_token", as: String.self, is: !.empty, required: true)
    validations.add(
      "code",
      as: String.self,
      is: .count(6...6) && .characterSet(CharacterSet(charactersIn: "0123456789")),
      required: true,
    )
  }
}
