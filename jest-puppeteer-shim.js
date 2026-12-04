// Copyright (c) Microsoft Corporation. All rights reserved.
// Licensed under the MIT License.

// Puppeteer is distributed as ESM only, which the Jest CommonJS runtime cannot parse.
// Load it with the native Node.js require (supports require(esm)) to bypass the Jest module loader.
// process.getBuiltinModule() is used because Jest replaces require('module').createRequire with its own loader.
const { createRequire } = process.getBuiltinModule('module');

// Export a mutable copy (ESM namespace objects are read-only) so tests can stub module members.
module.exports = { __esModule: true, ...createRequire(__filename)('puppeteer') };
