//
//  AddTOTPTableMigrations.swift
//  Training
//
//  Created by Yuya Oka on 2026/12/26.
//

import Fluent
import Foundation

/// TOTPテーブルを追加
struct AddTOTPTableMigrations: AsyncMigration {
  func prepare(on database: any Database) async throws {
    // totp
    try await database.schema(TOTP.schema)
      .id()
      .field("key", .string, .required)
      .field("state", .string, .required)
      .field("user_id", .uuid, .required, .references(User.schema, "id", onDelete: .cascade))
      .field("created", .double, .required)
      .field("updated", .double, .required)
      .unique(on: "user_id")
      .unique(on: "key")
      .create()
  }

  func revert(on database: any Database) async throws {
    try await database.schema(TOTP.schema).delete()
  }
}
