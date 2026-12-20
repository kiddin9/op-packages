'use strict';
let fs = require('fs');
let result = json(fs.readfile(ARGV[0]));
assert(result.request_names == true && length(result.names) == 1, 'only current approved names');
assert(length(keys(result)) == 6, 'strict request fields');
assert(result.names[0].id == '11111111-1111-4111-8111-111111111111', 'approved random id');
assert(result.names[0].hostname == 'Benjamins-MBP', 'hostname retained');
assert(length(keys(result.names[0])) == 2, 'no original identifiers or counters');
