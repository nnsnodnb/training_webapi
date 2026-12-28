//
//  RecoveryCode.swift
//  Training
//
//  Created by Yuya Oka on 2026/12/28.
//

import Crypto
import Fluent
import Foundation

final class RecoveryCode: Model, @unchecked Sendable {
  // MARK: - Properties
  static let schema = "recovery_codes"

  private static let alphabet = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")

  @ID(key: .id)
  var id: UUID?
  @Field(key: "code")
  var code: String
  @Parent(key: "user_id")
  var user: User
  @Timestamp(key: "created", on: .create)
  var created: Date?
  @Timestamp(key: "deleted", on: .delete)
  var deleted: Date?

  // MARK: - Initialize
  init() {
  }

  init(id: UUID? = nil, code: String, userID: User.IDValue, created: Date? = nil) {
    self.id = id
    self.code = code
    self.$user.id = userID
    self.created = created
  }

  static func generate() -> String {
    var generator = SystemRandomNumberGenerator()
    let chars = (0..<12).map { _ in
      alphabet.randomElement(using: &generator)!
    }
    // XXXX-XXXX-XXXX の形式
    return stride(from: 0, to: chars.count, by: 4)
      .map { String(chars[$0..<$0 + 4]) }
      .joined(separator: "-")
  }

  static func hashed(_ code: String) -> String {
    let normalized = code.uppercased().filter { $0 != "-" && !$0.isWhitespace }
    return SHA256.hash(data: Data(normalized.utf8))
      .map { String(format: "%02x", $0) }
      .joined()
  }
}
