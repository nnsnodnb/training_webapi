//
//  TestConfirmTOTPValidator.swift
//  Training
//
//  Created by Yuya Oka on 2026/12/29.
//

import Testing
@testable import Training
import Vapor

struct TestConfirmTOTPValidator {
  @Test("コードフォーマットが有効")
  func validate() async throws {
    try await makeRequest { request in
      let body = TOTPDTO.Input(code: "123456")
      try request.content.encode(body)

      #expect(throws: Never.self) {
        try ConfirmTOTPValidator.validate(content: request)
      }
    }
  }

  @Test(
    "コードフォーマットが無効",
    arguments: ["12345", "", "12345O"],
  )
  func validateCodeIsInvalid(code: String) async throws {
    try await makeRequest { request in
      let body = TOTPDTO.Input(code: code)
      try request.content.encode(body)

      #expect(throws: ValidationsError.self) {
        try ConfirmTOTPValidator.validate(content: request)
      }
    }
  }
}
