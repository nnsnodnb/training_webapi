//
//  ListResponse.swift
//  Training
//
//  Created by Yuya Oka on 2026/12/28.
//

import Foundation
import Vapor

struct ListResponse<T: Content>: Content {
  // MARK: - Properties
  let items: [T]
}
