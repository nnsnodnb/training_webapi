//
//  RecoveryCode.swift
//  Training
//
//  Created by Yuya Oka on 2026/12/28.
//

import Fluent
import Foundation

final class RecoveryCode: Model, @unchecked Sendable {
  // MARK: - Properties
  static let schema = "recovery_codes"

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

  init(id: UUID?, code: String, userID: User.IDValue, created: Date? = nil) {
    self.id = id
    self.code = code
    self.$user.id = userID
    self.created = created
  }

  func toDTO() -> RecoveryCodeDTO {
    .init(
      id: id,
      code: code,
      user: user.toDTO(),
      created: created,
      deleted: deleted,
    )
  }

  func toOutputDTO() -> RecoveryCodeDTO.Output {
    .init(
      code: code,
    )
  }
}
