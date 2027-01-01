//
//  APIError.swift
//  Training
//
//  Created by Yuya Oka on 2026/12/31.
//

import Foundation
import Vapor

struct APIError: Error {
  // MARK: - Properties
  let status: HTTPResponseStatus
  let content: any Content
}
