//
//  RecoveryCodeDTO.swift
//  Training
//
//  Created by Yuya Oka on 2026/12/28.
//

import Foundation
import Vapor

struct RecoveryCodeDTO: Content {
  // MARK: - Properties
  let id: UUID?
  let code: String
  let user: UserDTO?
  let created: Date?
  let deleted: Date?

  func toModel() -> RecoveryCode {
    let model = RecoveryCode()

    model.id = id
    model.code = code
    if let user {
      model.user = user.toModel()
    }
    model.created = created
    model.deleted = deleted
    return model
  }
}

// MARK: - Output
extension RecoveryCodeDTO {
  struct Output: Content {
    // MARK: - Properties
    let code: String
  }
}
