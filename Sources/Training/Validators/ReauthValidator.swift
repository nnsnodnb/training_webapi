//
//  ReauthValidator.swift
//  Training
//
//  Created by Yuya Oka on 2026/12/28.
//

import Foundation
import Vapor

struct ReauthValidator: Validatable {
  static func validations(_ validations: inout Validations) {
    validations.add("password", as: String.self, is: .count(8...))
  }
}
