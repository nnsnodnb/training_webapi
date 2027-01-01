//
//  Cookies.swift
//  Training
//
//  Created by Yuya Oka on 2026/12/31.
//

import Foundation
import Vapor

enum Cookies {
  static func createAuthTime() -> String {
    String(Int(Date.now.timeIntervalSince1970))
  }

  static func createCsrfToken() -> String {
    [UInt8].random(count: 32).hex
  }
}
