/// Every bank profile that ships inside the APK. Pure Dart so tests can read
/// it; a test checks this list against the assets/statement_profiles folder,
/// so a new profile file cannot be forgotten here.
const List<String> builtInProfileAssets = [
  'assets/statement_profiles/palmpay_xlsx.json',
  'assets/statement_profiles/providus_xlsx.json',
];
