import 'dart:io';

import 'package:code_assets/code_assets.dart';
import 'package:hooks/hooks.dart';
import 'package:native_toolchain_c/native_toolchain_c.dart';

/// Gives an app the library that `lib/src/bindings.dart` calls.
///
/// For Android and iOS the package has it ready-made. For any other system, clang compiles it here. An app that wants to
/// compile it for phones too has these lines in its pubspec.yaml:
///
/// ```yaml
/// hooks:
///   user_defines:
///     sqlite4:
///       compile: true
/// ```
void main(List<String> arguments) => build(arguments, (input, output) async {
  if (!input.config.buildCodeAssets) return;
  const asset = 'src/bindings.dart';
  final system = input.config.code.targetOS;
  final ready = input.packageRoot.resolve('native/${_folder(input.config.code)}/${system.dylibFileName('sqlite4')}');
  if (input.userDefines['compile'] != true && File.fromUri(ready).existsSync()) {
    output.dependencies.add(ready);
    output.assets.code.add(
      CodeAsset(package: input.packageName, name: asset, linkMode: DynamicLoadingBundled(), file: ready),
    );
    return;
  }
  await CBuilder.library(
    name: 'sqlite4',
    assetName: asset,
    sources: ['native/sqlite4.c'],
    includes: ['native'],
    std: 'gnu17',
    // The proofs let numbers and addresses wrap, and give bytes no types, so clang mustn't assume otherwise. tool/build.sh
    // has the same flags.
    flags: [
      '-fno-strict-aliasing',
      '-fno-strict-overflow',
      '-ffp-contract=off',
      '-fvisibility=hidden',
      if (system case .android || .iOS || .macOS) ...['-mllvm', '-inline-threshold=400'],
      if (system case .iOS || .macOS) ...['-headerpad_max_install_names', '-Wl,-dead_strip'],
      // Threads run its code when they end, so it has to stay loaded.
      if (system case .android || .linux) ...['-Wl,-soname,libsqlite4.so', '-Wl,-z,nodelete', '-Wl,--gc-sections'],
      if (system == .android) '-Wl,-z,max-page-size=16384',
    ],
    libraries: [
      if (system case .android) 'log',
      if (system case .linux) ...['m', 'pthread'],
    ],
  ).run(input: input, output: output);
});

/// Where the ready-made library for this system and processor is.
String _folder(CodeConfig code) => switch (code.targetOS) {
  .iOS when code.iOS.targetSdk == .iPhoneSimulator => 'ios_simulator/${code.targetArchitecture}',
  final system => '${'$system'.toLowerCase()}/${code.targetArchitecture}',
};
