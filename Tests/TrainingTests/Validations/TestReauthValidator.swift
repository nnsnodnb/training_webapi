//
//  TestReauthValidator.swift
//  Training
//
//  Created by Yuya Oka on 2026/12/29.
//

import Testing
@testable import Training
import Vapor

struct TestReauthValidator {
  @Test("パスワードが有効")
  func validate() async throws {
    try await makeRequest { request in
      let body = UserDTO.PasswordInput(password: "very_secret_password")
      try request.content.encode(body)

      #expect(throws: Never.self) {
        try ReauthValidator.validate(content: request)
      }
    }
  }

  @Test(
    "パスワードが無効",
    arguments: ["", "1234567", "abcdefg"],
  )
  func validatePasswordIsInvalid(password: String) async throws {
    try await makeRequest { request in
      let body = UserDTO.PasswordInput(password: password)
      try request.content.encode(body)

      #expect(throws: ValidationsError.self) {
        try ReauthValidator.validate(content: request)
      }
    }
  }
}
