import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  const readWrite =
      '<key>com.apple.security.files.user-selected.read-write</key>';
  const readOnly =
      '<key>com.apple.security.files.user-selected.read-only</key>';
  const sandbox = '<key>com.apple.security.app-sandbox</key>';

  test('Release entitlement grants read-write user-selected files', () {
    final release =
        File('macos/Runner/Release.entitlements').readAsStringSync();
    expect(release, contains(readWrite));
    expect(release, isNot(contains(readOnly)));
    expect(release, contains(sandbox));
    expect(
      release,
      contains('<key>com.apple.security.network.client</key>'),
    );
    expect(
      release,
      contains('<key>com.apple.security.personal-information.location</key>'),
    );
    expect(
      release,
      contains(
        '<key>com.apple.security.personal-information.photos-library</key>',
      ),
    );
  });

  test('Debug and Profile use the same read-write sandbox entitlement', () {
    final debugProfile =
        File('macos/Runner/DebugProfile.entitlements').readAsStringSync();
    expect(debugProfile, contains(readWrite));
    expect(debugProfile, isNot(contains(readOnly)));
    expect(debugProfile, contains(sandbox));
  });

  test('Xcode Debug, Profile, and Release reference the intended files', () {
    final project =
        File('macos/Runner.xcodeproj/project.pbxproj').readAsStringSync();
    expect(
      RegExp(
        r'CODE_SIGN_ENTITLEMENTS = Runner/DebugProfile\.entitlements;',
      ).allMatches(project),
      hasLength(2),
    );
    expect(
      RegExp(
        r'CODE_SIGN_ENTITLEMENTS = Runner/Release\.entitlements;',
      ).allMatches(project),
      hasLength(1),
    );
  });
}
