import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'bank_profile.dart';
import 'built_in_profiles.dart';

/// Loads the bank profiles that ship inside the APK.
class ProfileLoader {
  ProfileLoader._();

  /// A profile that fails to load is skipped and logged, so one broken file
  /// never takes the importer down.
  static Future<List<BankProfile>> loadBuiltIn([AssetBundle? bundle]) async {
    final source = bundle ?? rootBundle;
    final profiles = <BankProfile>[];
    for (final path in builtInProfileAssets) {
      try {
        profiles.add(BankProfile.fromJsonString(await source.loadString(path)));
      } catch (e) {
        debugPrint('Statement profile $path could not be loaded: $e');
      }
    }
    return profiles;
  }
}
