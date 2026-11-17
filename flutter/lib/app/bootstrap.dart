// One name, two builds: the phone app wires SQLCipher, background jobs, notifications and
// on-device models; the browser build wires none of those. The compiler picks the file, so
// the browser build never even sees the phone-only packages.
export 'bootstrap_io.dart' if (dart.library.js_interop) 'bootstrap_web.dart';
