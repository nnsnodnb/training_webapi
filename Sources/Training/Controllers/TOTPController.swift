//
//  TOTPController.swift
//  Training
//
//  Created by Yuya Oka on 2026/12/27.
//

import Authentication
import Crypto
import Fluent
import Foundation
import JWT
import Vapor

struct TOTPController: RouteCollection {
  func boot(routes: any RoutesBuilder) throws {
    let users = routes.grouped("v1", "users", "me", "totp")
      .grouped(JWTBearerAuthenticator())
      .grouped(UserDTO.guardMiddleware())
    // GET /v1/users/me/totp/
    users.get(use: getTOTP)
    // POST /v1/users/me/totp/
    users.post(use: createTOTP)
    // DELETE /v1/users/me/totp/
    users.delete(use: deleteTOTP)
    // POST /v1/users/me/totp/confirm/
    users.post("confirm", use: confirmTOTP)
  }

  @Sendable
  func getTOTP(request: Request) async throws -> Response {
    let user = try request.auth.require(UserDTO.self).toModel()
    let userID = try user.requireID()
    guard let totp = try await TOTP.query(on: request.db)
      .join(User.self, on: \TOTP.$user.$id == \User.$id)
      .filter(User.self, \.$id == userID)
      .with(\.$user)
      .first()
    else {
      throw Abort(.notFound)
    }

    let dto = try totp.toOutputDTO(host: nil)
    let response = Response(status: .ok)
    try response.content.encode(dto)
    return response
  }

  @Sendable
  func createTOTP(request: Request) async throws -> Response {
    let user = try request.auth.require(UserDTO.self).toModel()
    let userID = try user.requireID()
    let payload: JWTPayload
    do {
      payload = try await request.jwt.verify(as: JWTPayload.self)
    } catch {
      throw Abort(.unauthorized)
    }
    guard payload.authTime.value.addingTimeInterval(5 * 60) > Date.now else {
      // 5分以上経過しているので再認証が必要
      throw Abort(.forbidden, reason: "reauth_required")
    }
    // TOTPは1ユーザーにつき1つしか作れない
    // swiftlint:disable:next contains_over_first_not_nil
    guard try await TOTP.query(on: request.db)
      .join(User.self, on: \TOTP.$user.$id == \User.$id)
      .filter(User.self, \.$id == userID)
      .with(\.$user)
      .first() == nil
    else {
      throw Abort(.conflict, reason: "totp_already_registered")
    }
    // URI作成のためHostを必要とする
    guard let host = request.headers["Host"].first else {
      throw Abort(.badRequest)
    }

    let symmetricKey = SymmetricKey(size: .bits256)
    let key = symmetricKey.withUnsafeBytes { Data($0) }
    let totp = TOTP()
    totp.key = key
    totp.$user.id = userID
    totp.state = .pending

    try await totp.save(on: request.db)
    try await totp.$user.load(on: request.db)
    let dto = try totp.toOutputDTO(host: host)

    let response = Response(status: .created)
    try response.content.encode(dto)
    return response
  }

  @Sendable
  func deleteTOTP(request: Request) async throws -> Response {
    let user = try request.auth.require(UserDTO.self).toModel()
    let userID = try user.requireID()
    let payload: JWTPayload
    do {
      payload = try await request.jwt.verify(as: JWTPayload.self)
    } catch {
      throw Abort(.unauthorized)
    }
    guard payload.authTime.value.addingTimeInterval(5 * 60) > Date.now else {
      // 5分以上経過しているので再認証が必要
      throw Abort(.forbidden, reason: "reauth_required")
    }
    guard let totp = try await TOTP.query(on: request.db)
      .join(User.self, on: \TOTP.$user.$id == \User.$id)
      .filter(User.self, \.$id == userID)
      .with(\.$user)
      .first()
    else {
      throw Abort(.notFound)
    }

    try await totp.delete(on: request.db)
    return Response(status: .noContent)
  }

  @Sendable
  func confirmTOTP(request: Request) async throws -> Response {
    let userID = try request.auth.require(UserDTO.self).toModel().requireID()

    let result: ListResponse<String>? = try await request.db.transaction { database in
      guard let totp = try await TOTP.query(on: database)
        .join(User.self, on: \TOTP.$user.$id == \User.$id)
        .filter(User.self, \.$id == userID)
        .filter(TOTP.self, \.$state == .pending)
        .with(\.$user)
        .first()
      else {
        throw Abort(.badRequest)
      }
      // 5分以上経過しているので確認を無効とする
      guard let created = totp.created, created.addingTimeInterval(5 * 60) > Date.now else {
        try await totp.delete(on: database)
        return nil
      }

      try ConfirmTOTPValidator.validate(content: request)
      let dto = try request.content.decode(TOTPDTO.Input.self)
      let key = SymmetricKey(data: totp.key)
      let authenticator = Authentication::TOTP(key: key, digest: .sha256, digits: .six, interval: 30)
      guard authenticator.generate(time: .now, range: 1).contains(dto.code) else {
        throw Abort(.badRequest, reason: "invalid_code")
      }

      totp.state = .enabled
      // リカバリーコードの発行
      let codes = (0..<10).map { _ in RecoveryCode.generate() }
      let models = codes.map { code in
        let model = RecoveryCode()
        model.code = RecoveryCode.hashed(code)
        model.$user.id = userID
        return model
      }

      try await totp.save(on: database)
      try await models.create(on: database)
      // ユーザーには生のものを返す
      return ListResponse<String>(items: codes)
    }

    guard let result else {
      throw Abort(.badRequest, reason: "expired_mfa_token")
    }

    let response = Response(status: .ok)
    try response.content.encode(result, as: .json)
    return response
  }
}
