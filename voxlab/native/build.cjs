// Builds the native engine.
//   node native/build.cjs          -> native/bin/voxlab-audio.exe (Windows; cross-compiles from Linux with mingw-w64)
//   node native/build.cjs --host   -> native/bin/voxlab-audio-host on Linux/macOS (offline DSP tests only).
//                                     On Windows the real exe is the test build, so --host builds that.
const { execFileSync } = require('child_process');
const fs = require('fs'), path = require('path');
const dir = __dirname, bin = path.join(dir, 'bin');
fs.mkdirSync(bin, { recursive: true });
const win = process.platform === 'win32';
const host = process.argv.includes('--host') && !win;
const common = ['-O2', '-std=c++17', '-Wall', '-Wextra', '-Wno-unused-parameter', '-Wno-missing-field-initializers', path.join(dir, 'main.cpp')];
const [cmd, args] = host
  ? ['g++', [...common, '-pthread', '-o', path.join(bin, 'voxlab-audio-host')]]
  : [win ? 'g++' : 'x86_64-w64-mingw32-g++', [...common, '-static', '-s', '-o', path.join(bin, 'voxlab-audio.exe'), '-lole32', '-lavrt', '-luuid', '-loleaut32']];
console.log(cmd, args.join(' '));
execFileSync(cmd, args, { stdio: 'inherit' });
console.log('built', host ? 'native/bin/voxlab-audio-host' : 'native/bin/voxlab-audio.exe');
