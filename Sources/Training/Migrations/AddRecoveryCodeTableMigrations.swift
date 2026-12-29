//
//  AddRecoveryCodeTableMigrations.swift
//  Training
//
//  Created by Yuya Oka on 2026/12/28.
//

import FluentKit
import Foundation

struct AddRecoveryCodeTableMigrations: AsyncMigration {
  func prepare(on database: any Database) async throws {
    // recovery_codes
    try await database.schema(RecoveryCode.schema)
      .id()
      .field("code", .string, .required)
      .field("user_id", .uuid, .required, .references(User.schema, "id", onDelete: .cascade))
      .field("created", .double, .required)
      .field("deleted", .double)
      .unique(on: "code", "user_id")
      .create()
  }

  func revert(on database: any Database) async throws {
    try await database.schema(RecoveryCode.schema).delete()
  }
}
