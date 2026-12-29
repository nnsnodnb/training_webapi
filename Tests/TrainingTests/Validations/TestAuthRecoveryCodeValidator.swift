//
//  TestAuthRecoveryCodeValidator.swift
//  Training
//
//  Created by Yuya Oka on 2026/12/29.
//

import Testing
@testable import Training
import Vapor

struct TestAuthRecoveryCodeValidator {
  @Test("すべてのフィールドを入力")
  func validate() async throws {
    try await makeRequest { request in
      let body = MFAToken(mfaToken: "stub_mfa_token", code: "XXXX-XXXX-XXXX")
      try request.content.encode(body)

      #expect(throws: Never.self) {
        try AuthRecoveryCodeValidator.validate(content: request)
      }
    }
  }

  @Test("mfa_tokenは空")
  func validateMFATokenIsEmpty() async throws {
    try await makeRequest { request in
      let body = MFAToken(mfaToken: "", code: "XXXX-XXXX-XXXX")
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

  @Test("codeが無効なフォーマット")
  func validateCodeIsInvalidFormat() async throws {
    try await makeRequest { request in
      let body = MFAToken(mfaToken: "stub_mfa_token", code: "1XXX-LXXX-IXXX")
      try request.content.encode(body)

      #expect(throws: ValidationsError.self) {
        try AuthRecoveryCodeValidator.validate(content: request)
      }
    }
  }
}
