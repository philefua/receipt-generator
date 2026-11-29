/// The kinds of spending the importer recognises. Each business maps every
/// type to one of its own expense categories on first use, so no category
/// names or payee names from any one business are built in.
///
/// [keywords] are whole words looked for in the transfer narration the sender
/// typed. [labelPrefixes] are the start of a bank-supplied row label, written
/// with spaces and punctuation removed and in capitals ("TOPUPAIRTIME").
enum CategoryType {
  airtimeData(
    'airtime_data',
    'Airtime / data',
    keywords: {'airtime', 'data', 'recharge'},
    labelPrefixes: ['TOPUPAIRTIME', 'BUYDATA', 'AIRTIME', 'DATABUNDLE'],
  ),
  fuelTransport(
    'fuel_transport',
    'Fuel / transport',
    keywords: {'fuel', 'petrol', 'diesel', 'transport', 'fare', 'logistics'},
    labelPrefixes: ['FUEL'],
  ),
  wages(
    'wages',
    'Wages',
    keywords: {'salary', 'salaries', 'wage', 'wages', 'staff', 'stipend'},
    labelPrefixes: [],
  ),
  materialsSupplies(
    'materials_supplies',
    'Materials / supplies',
    keywords: {
      'material',
      'materials',
      'supplies',
      'supply',
      'paper',
      'ink',
      'toner',
      'vinyl',
      'lamination',
      'stationery',
    },
    labelPrefixes: [],
  ),
  repairs(
    'repairs',
    'Repairs',
    keywords: {'repair', 'repairs', 'repairing', 'maintenance', 'servicing'},
    labelPrefixes: [],
  ),
  utilities(
    'utilities',
    'Utilities',
    keywords: {'electricity', 'nepa', 'water', 'utility', 'utilities'},
    labelPrefixes: ['ELECTRICITY'],
  ),
  bankCharges(
    'bank_charges',
    'Bank charges',
    keywords: {'charge', 'charges', 'fee', 'fees', 'levy'},
    labelPrefixes: [
      'MISCSMSALERT',
      'ACCOUNTMAINTENANCE',
      'VALUEADDEDTAX',
      'SUBSCRIPTIONTOKEN',
      'STAMPDUTY',
      'ELECTRONICMONEYTRANSFERLEVY',
      'COMMISSION',
      'VAT',
    ],
  ),
  adsMarketing(
    'ads_marketing',
    'Ads / marketing',
    keywords: {
      'ads',
      'advert',
      'adverts',
      'advertising',
      'marketing',
      'promo',
      'promotion',
      'flyer',
      'flyers',
      'banner',
      'boost',
    },
    labelPrefixes: [],
  ),
  legalRegistration(
    'legal_registration',
    'Legal / registration',
    keywords: {'cac', 'registration', 'legal', 'permit', 'licence', 'license'},
    labelPrefixes: ['LEGALSEARCHFEES'],
  );

  /// Stable id used in saved rules and exported JSON. Never rename.
  final String id;
  final String label;
  final Set<String> keywords;
  final List<String> labelPrefixes;

  const CategoryType(
    this.id,
    this.label, {
    required this.keywords,
    required this.labelPrefixes,
  });

  static CategoryType? fromId(String? id) {
    for (final t in CategoryType.values) {
      if (t.id == id) return t;
    }
    return null;
  }
}
