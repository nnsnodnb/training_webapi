//
//  TestAuthTOTPValidator.swift
//  Training
//
//  Created by Yuya Oka on 2026/12/29.
//

import Testing
@testable import Training
import Vapor

struct TestAuthTOTPValidator {
  @Test("すべてのフィールドを入力")
  func validate() async throws {
    try await makeRequest { request in
      let body = MFAToken(mfaToken: "stub_mfa_token", code: "123456")
      try request.content.encode(body)

      #expect(throws: Never.self) {
        try AuthTOTPValidator.validate(content: request)
      }
    }
  }

  @Test("mfa_tokenは空")
  func validateMFATokenIsEmpty() async throws {
    try await makeRequest { request in
      let body = MFAToken(mfaToken: "", code: "123456")
      try request.content.encode(body)

      #expect(throws: ValidationsError.self) {
        try AuthRecoveryCodeValidator.validate(content: request)
      }
    }
  }

  @Test("codeは空")
  func validateCodeIsEmpty() async throws {
    try await makeRequest { request in
      let body = MFAToken(mfaToken: "stub_mfa_token", code: "")
      try request.content.encode(body)

      #expect(throws: ValidationsError.self) {
        try AuthRecoveryCodeValidator.validate(content: request)
      }
    }
  }

  @Test(
    "codeが無効なフォーマット",
    arguments: ["12345", "", "12345O"],
  )
  func validateCodeIsInvalidFormat(code: String) async throws {
    try await makeRequest { request in
      let body = MFAToken(mfaToken: "stub_mfa_token", code: code)
      try request.content.encode(body)

      #expect(throws: ValidationsError.self) {
        try AuthRecoveryCodeValidator.validate(content: request)
      }
    }
  }
}
