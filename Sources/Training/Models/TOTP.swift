//
//  TOTP.swift
//  Training
//
//  Created by Yuya Oka on 2026/12/26.
//

import Fluent
import Foundation
import Vapor

final class TOTP: Model, @unchecked Sendable {
  // MARK: - Stateu
  public enum State: String, CaseIterable, Codable {
    case pending
    case enabled
  }

  // MARK: - Properties
  static let schema = "totp"

  @ID(key: .id)
  var id: UUID?
  @Field(key: "key")
  var key: Data
  @Enum(key: "state")
  var state: State
  @Parent(key: "user_id")
  var user: User
  @Timestamp(key: "created", on: .create, format: .unix)
  var created: Date?
  @Timestamp(key: "updated", on: .update, format: .unix)
  var updated: Date?

  // MARK: - Initialize
  init() {
  }

  init(id: UUID? = nil, key: Data, state: State, userID: User.IDValue, created: Date? = nil, updated: Date? = nil) {
    self.id = id
    self.key = key
    self.state = state
    self.$user.id = userID
    self.$user.id = userID
    self.created = created
    self.updated = updated
  }

  func toDTO() -> TOTPDTO {
    .init(
      id: id,
      key: key,
      state: state,
      user: user.toDTO(),
      created: created,
      updated: updated,
    )
  }

  func toOutputDTO(host: String?) throws -> TOTPDTO.Output {
    let userDTO = user.toOutputDTO()
    let uri: String?
    if let host {
      var urlComponents = URLComponents(string: "otpauth://")!
      urlComponents.host = "totp"
      urlComponents.path = "/training-api:\(userDTO.username)@\(host)"
      let secret = key.base32EncodedString()
        .replacingOccurrences(of: "=", with: "")
      urlComponents.queryItems = [
        .init(name: "secret", value: secret),
        .init(name: "issuer", value: "training-api"),
        .init(name: "algorithm", value: "SHA256"),
        .init(name: "digits", value: "6"),
        .init(name: "period", value: "30"),
      ]
      guard let urlString = urlComponents.string else {
        throw Abort(.internalServerError)
      }
      uri = urlString
    } else {
      uri = nil
    }

    return .init(
      id: id,
      uri: uri,
      state: state,
      user: userDTO,
      created: created,
      updated: updated,
    )
  }
}
