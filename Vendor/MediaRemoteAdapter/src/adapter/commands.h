// Copyright (c) 2026 Jonas van den Berg
// This file is licensed under the BSD 3-Clause License.

#ifndef MEDIAREMOTEADAPTER_COMMANDS_H
#define MEDIAREMOTEADAPTER_COMMANDS_H

#import <Foundation/Foundation.h>

// Query the default player and return serializable command dictionaries.
void fetchSupportedCommands(void (^completion)(NSArray *list));

// Convert without taking ownership. Also used for per-player queries.
NSArray *convertSupportedCommandsList(NSArray *commands);

#endif // MEDIAREMOTEADAPTER_COMMANDS_H
