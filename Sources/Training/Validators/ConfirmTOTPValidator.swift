//
//  ConfirmTOTPValidator.swift
//  Training
//
//  Created by Yuya Oka on 2026/12/27.
//

import Vapor

struct ConfirmTOTPValidator: Validatable {
  static func validations(_ validations: inout Validations) {
    validations.add(
      "code",
      as: String.self,
      is: .count(6...6) && .characterSet(CharacterSet(charactersIn: "0123456789")),
      required: true,
    )
  }
}
