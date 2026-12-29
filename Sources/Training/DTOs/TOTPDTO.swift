//
//  TOTPDTO.swift
//  Training
//
//  Created by Yuya Oka on 2026/12/26.
//

import Fluent
import Foundation
import Vapor

struct TOTPDTO: Content {
  // MARK: - Properties
  var id: UUID?
  var key: Data
  var state: TOTP.State
  var user: UserDTO?
  var created: Date?
  var updated: Date?

  func toModel() -> TOTP {
    let model = TOTP()

    model.id = id
    model.key = key
    model.state = state
    if let user, let userID = user.id {
      model.$user.id = userID
    }
    if let created {
      model.created = created
    }
    if let updated {
      model.updated = updated
    }
    return model
  }
}

// MARK: - Input
extension TOTPDTO {
  struct Input: Content {
    let code: String
  }
}

// MARK: - Output
extension TOTPDTO {
  struct Output: Content {
    let id: UUID?
    let uri: String?
    let state: TOTP.State
    let user: UserDTO.Output?
    var created: Date?
    var updated: Date?
  }
}
