import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:sqflite/sqflite.dart';
import 'package:path/path.dart';
import '../../services/logging_service.dart';
import '../../utils/catalog_ref.dart';

/// FlightLog.db - Main application database
///
/// BACKUP STRATEGY:
/// - This database is stored in getDatabasesPath() (databases directory)
/// - Automatically backed up via Android Auto Backup (domain="database")
/// - Includes all user data: flights, sites, wings, wing_aliases
/// - Also includes reference tables: pge_sites, pge_sites_metadata, country_codes
///
/// REFERENCE TABLES IN BACKUP:
/// - pge_sites: Worldwide paragliding sites from bundled CSV (re-downloadable)
/// - country_codes: ISO 3166-1 alpha-2 lookup table (static reference data)
/// - These tables MUST stay in this database for JOINs to work efficiently
/// - Cannot selectively exclude tables (Android backs up entire database files)
/// - Acceptable tradeoff: They're small and re-loadable from assets/data/world_sites_extracted.csv.gz
///
/// DATABASE LOCATIONS:
/// - FlightLog.db (this file): getDatabasesPath() - BACKED UP
/// - airspace_cache.db: getApplicationDocumentsDirectory() - NOT backed up (re-downloadable)
///
/// See: android/app/src/main/res/xml/backup_rules.xml for full backup configuration
class DatabaseHelper {
  static const _databaseName = "FlightLog.db";
  /// Current schema version - tests assert against this rather than a literal
  static const databaseVersion = 6; // v6: live pilot watch list and last positions

  // Singleton pattern
  DatabaseHelper._privateConstructor();
  static final DatabaseHelper instance = DatabaseHelper._privateConstructor();

  /// Where the database lives. Tests set this to [inMemoryDatabasePath] so each
  /// test process gets a private database that costs nothing to build and
  /// leaves no temp directory behind. Production never sets it.
  static String? databasePathOverride;

  static Future<Database>? _databaseFuture;

  /// The shared connection, opened on first use.
  ///
  /// Memoises the *future*, not the resolved value. `_database ??= await
  /// _initDatabase()` reads as equivalent but is not: the `await` suspends
  /// before the assignment, so two callers can both find the field null and
  /// both open a connection. Worse, while one slow open is in flight every
  /// further caller starts another one - under load that multiplied into
  /// repeated schema creation and country-code seeding. Assigning the future
  /// happens synchronously, so later callers await the same open. Same shape
  /// as AppInitializationService.ensureTables().
  Future<Database> get database => _databaseFuture ??= _openDatabase();

  Future<String> _databasePath() async =>
      databasePathOverride ?? join(await getDatabasesPath(), _databaseName);

  /// Opens the database, clearing the memo if the open fails so a rejected
  /// future is never cached - one transient failure must not poison every
  /// later call.
  Future<Database> _openDatabase() async {
    try {
      return await _initDatabase();
    } catch (_) {
      _databaseFuture = null;
      rethrow;
    }
  }

  /// Initialize the database, creating the schema or upgrading it.
  ///
  /// The app is published, so every schema or data change needs a real
  /// migration in [_onUpgrade]. "Clear app data and re-import" is a development
  /// convenience only - for a user it destroys a flight log that exists nowhere
  /// else. Bump [databaseVersion] and add an `if (oldVersion < N)` branch.
  Future<Database> _initDatabase() async {
    final path = await _databasePath();
    LoggingService.database('INIT', 'Opening database at: $path');

    final db = await openDatabase(
      path,
      version: databaseVersion,
      onCreate: _onCreate,
      onUpgrade: _onUpgrade,
    );

    return db;
  }

  Future<void> _onCreate(Database db, int version) async {
    await db.execute('''
      CREATE TABLE flights (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        date TEXT NOT NULL,
        launch_time TEXT NOT NULL,
        landing_time TEXT NOT NULL,
        duration INTEGER NOT NULL,
        launch_site_id INTEGER,
        launch_latitude REAL,
        launch_longitude REAL,
        launch_altitude REAL,
        landing_latitude REAL,
        landing_longitude REAL,
        landing_altitude REAL,
        landing_description TEXT,
        max_altitude REAL,
        max_climb_rate REAL,
        max_sink_rate REAL,
        max_climb_rate_5_sec REAL,
        max_sink_rate_5_sec REAL,
        distance REAL,
        straight_distance REAL,
        fai_triangle_distance REAL,
        fai_triangle_points TEXT,
        wing_id INTEGER,
        notes TEXT,
        track_log_path TEXT,
        original_filename TEXT,
        source TEXT CHECK(source IN ('manual', 'igc', 'parajournal')),
        timezone TEXT,
        created_at TEXT DEFAULT CURRENT_TIMESTAMP,
        updated_at TEXT DEFAULT CURRENT_TIMESTAMP,
        max_ground_speed REAL,
        avg_ground_speed REAL,
        thermal_count INTEGER,
        avg_thermal_strength REAL,
        total_time_in_thermals INTEGER,
        best_thermal REAL,
        avg_ld REAL,
        longest_glide REAL,
        climb_percentage REAL,
        gps_fix_quality REAL,
        recording_interval REAL,
        takeoff_index INTEGER,
        landing_index INTEGER,
        detected_takeoff_time TEXT,
        detected_landing_time TEXT,
        closing_point_index INTEGER,
        closing_distance REAL,
        FOREIGN KEY (launch_site_id) REFERENCES sites (id),
        FOREIGN KEY (wing_id) REFERENCES wings (id)
      )
    ''');

    await db.execute('''
      CREATE TABLE sites (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        latitude REAL NOT NULL,
        longitude REAL NOT NULL,
        altitude REAL,
        country TEXT,
        custom_name INTEGER DEFAULT 0,
        -- Which catalogue entry describes this launch, as the contributing
        -- guide's own key: 'pge:4632', 'ansg:106-28'. Text, and stable across a
        -- catalogue rebuild without depending on anything the app controls - the
        -- catalogue's own id is assigned by a registry in the producer's
        -- repository, and when it moved, flown sites silently rendered another
        -- launch's altitude, wind and guide tabs.
        catalog_ref TEXT,
        is_favorite INTEGER DEFAULT 0,
        created_at TEXT DEFAULT CURRENT_TIMESTAMP
      )
    ''');

    await db.execute('''
      CREATE TABLE wings (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        manufacturer TEXT,
        model TEXT,
        size TEXT,
        color TEXT,
        purchase_date TEXT,
        active INTEGER DEFAULT 1,
        notes TEXT,
        created_at TEXT DEFAULT CURRENT_TIMESTAMP
      )
    ''');

    await db.execute('''
      CREATE TABLE wing_aliases (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        wing_id INTEGER NOT NULL,
        alias_name TEXT NOT NULL,
        created_at TEXT DEFAULT CURRENT_TIMESTAMP,
        FOREIGN KEY (wing_id) REFERENCES wings (id) ON DELETE CASCADE,
        UNIQUE(alias_name)
      )
    ''');

    // Create country codes table for ISO 3166-1 alpha-2 mappings (shared with PGE database)
    await db.execute('''
      CREATE TABLE IF NOT EXISTS country_codes (
        code TEXT PRIMARY KEY,
        name TEXT NOT NULL
      )
    ''');

    // Add the live-pilot watch list tables (v6).
    await createLivePilotTables(db);

    // Initialize country codes
    await _initializeCountryCodes(db);

    // Create optimized indexes for query performance
    await _createIndexes(db);
  }
  
  /// Create the live-pilot watch list and last-position tables.
  ///
  /// Shared by fresh installs and the v5 -> v6 upgrade. The statements use
  /// IF NOT EXISTS so the upgrade can re-enter safely.
  @visibleForTesting
  Future<void> createLivePilotTables(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS tracked_pilots (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        display_name TEXT NOT NULL,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS tracked_pilot_identifiers (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        pilot_id INTEGER NOT NULL,
        source TEXT NOT NULL,
        external_id TEXT NOT NULL,
        created_at TEXT NOT NULL,
        UNIQUE(source, external_id),
        FOREIGN KEY (pilot_id) REFERENCES tracked_pilots (id) ON DELETE CASCADE
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS live_pilot_positions (
        pilot_id INTEGER PRIMARY KEY,
        source TEXT NOT NULL,
        source_id TEXT NOT NULL,
        latitude REAL NOT NULL,
        longitude REAL NOT NULL,
        altitude_m REAL,
        groundspeed_kmh REAL,
        heading_deg REAL,
        reported_at TEXT NOT NULL,
        saved_at TEXT NOT NULL,
        tracking_delay_minutes INTEGER NOT NULL DEFAULT 0,
        FOREIGN KEY (pilot_id) REFERENCES tracked_pilots (id) ON DELETE CASCADE
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_tracked_pilot_identifiers_pilot_id '
      'ON tracked_pilot_identifiers(pilot_id)',
    );
  }

  /// Create database indexes for optimal query performance
  Future<void> _createIndexes(Database db) async {
    LoggingService.database('INDEX', 'Creating essential indexes');
    
    try {
      // Essential indexes for <5000 records
      
      // 1. Foreign key index for launch site joins (used in almost every query)
      await db.execute('CREATE INDEX IF NOT EXISTS idx_flights_launch_site ON flights(launch_site_id)');
      
      // 2. Foreign key index for wing joins
      await db.execute('CREATE INDEX IF NOT EXISTS idx_flights_wing ON flights(wing_id)');
      
      // 3. Composite index for most common query pattern: ORDER BY date DESC, launch_time DESC
      await db.execute('CREATE INDEX IF NOT EXISTS idx_flights_date_time ON flights(date DESC, launch_time DESC)');
      
      // 4. Index for wing aliases lookup
      await db.execute('CREATE INDEX IF NOT EXISTS idx_wing_aliases_wing_id ON wing_aliases(wing_id)');
      await db.execute('CREATE INDEX IF NOT EXISTS idx_wing_aliases_alias_name ON wing_aliases(alias_name)');

      // 5. Spatial indexes for sites table to optimize bounding box queries
      // These are critical for getSitesInBounds() performance
      await db.execute('CREATE INDEX IF NOT EXISTS idx_sites_latitude ON sites(latitude)');
      await db.execute('CREATE INDEX IF NOT EXISTS idx_sites_longitude ON sites(longitude)');
      // Composite index for the most common spatial query pattern
      await db.execute('CREATE INDEX IF NOT EXISTS idx_sites_lat_lon ON sites(latitude, longitude)');

      // 6. Index for site name searches
      // Used in searchSitesByName() for autocomplete and site search features
      await db.execute('CREATE INDEX IF NOT EXISTS idx_sites_name ON sites(name)');

      // 7. Index for PGE site foreign key relationship
      // Critical for deduplication and site linking operations
      await db.execute('CREATE INDEX IF NOT EXISTS idx_sites_catalog_ref ON sites(catalog_ref)');

      // 8. Index for country code lookups
      await db.execute('CREATE INDEX IF NOT EXISTS idx_country_codes_code ON country_codes(code)');

      LoggingService.database('INDEX', 'Successfully created essential indexes');
    } catch (e) {
      LoggingService.error('DatabaseHelper: Failed to create indexes', e);
      rethrow;
    }
  }

  /// Initialize country codes table with ISO 3166-1 alpha-2 mappings
  Future<void> _initializeCountryCodes(Database db) async {
    try {
      // Check if country codes are already populated
      final existingCount = Sqflite.firstIntValue(
        await db.rawQuery('SELECT COUNT(*) FROM country_codes')
      ) ?? 0;

      if (existingCount > 0) {
        LoggingService.database('INIT', 'Country codes already initialized: $existingCount countries');
        return;
      }

      LoggingService.database('INIT', 'Initializing country codes table');

      // Insert country codes using batch for performance
      final batch = db.batch();

      // ISO 3166-1 alpha-2 country codes (simplified names for readability)
      final countryCodes = {
        'AD': 'Andorra', 'AE': 'United Arab Emirates', 'AF': 'Afghanistan',
        'AG': 'Antigua and Barbuda', 'AI': 'Anguilla', 'AL': 'Albania',
        'AM': 'Armenia', 'AO': 'Angola', 'AQ': 'Antarctica',
        'AR': 'Argentina', 'AS': 'American Samoa', 'AT': 'Austria',
        'AU': 'Australia', 'AW': 'Aruba', 'AX': 'Åland Islands',
        'AZ': 'Azerbaijan', 'BA': 'Bosnia and Herzegovina', 'BB': 'Barbados',
        'BD': 'Bangladesh', 'BE': 'Belgium', 'BF': 'Burkina Faso',
        'BG': 'Bulgaria', 'BH': 'Bahrain', 'BI': 'Burundi',
        'BJ': 'Benin', 'BL': 'Saint Barthélemy', 'BM': 'Bermuda',
        'BN': 'Brunei', 'BO': 'Bolivia', 'BQ': 'Bonaire',
        'BR': 'Brazil', 'BS': 'Bahamas', 'BT': 'Bhutan',
        'BV': 'Bouvet Island', 'BW': 'Botswana', 'BY': 'Belarus',
        'BZ': 'Belize', 'CA': 'Canada', 'CC': 'Cocos Islands',
        'CD': 'Congo (DRC)', 'CF': 'Central African Republic', 'CG': 'Congo',
        'CH': 'Switzerland', 'CI': 'Côte d\'Ivoire', 'CK': 'Cook Islands',
        'CL': 'Chile', 'CM': 'Cameroon', 'CN': 'China',
        'CO': 'Colombia', 'CR': 'Costa Rica', 'CU': 'Cuba',
        'CV': 'Cabo Verde', 'CW': 'Curaçao', 'CX': 'Christmas Island',
        'CY': 'Cyprus', 'CZ': 'Czech Republic', 'DE': 'Germany',
        'DJ': 'Djibouti', 'DK': 'Denmark', 'DM': 'Dominica',
        'DO': 'Dominican Republic', 'DZ': 'Algeria', 'EC': 'Ecuador',
        'EE': 'Estonia', 'EG': 'Egypt', 'EH': 'Western Sahara',
        'ER': 'Eritrea', 'ES': 'Spain', 'ET': 'Ethiopia',
        'FI': 'Finland', 'FJ': 'Fiji', 'FK': 'Falkland Islands',
        'FM': 'Micronesia', 'FO': 'Faroe Islands', 'FR': 'France',
        'GA': 'Gabon', 'GB': 'United Kingdom', 'GD': 'Grenada',
        'GE': 'Georgia', 'GF': 'French Guiana', 'GG': 'Guernsey',
        'GH': 'Ghana', 'GI': 'Gibraltar', 'GL': 'Greenland',
        'GM': 'Gambia', 'GN': 'Guinea', 'GP': 'Guadeloupe',
        'GQ': 'Equatorial Guinea', 'GR': 'Greece', 'GS': 'South Georgia',
        'GT': 'Guatemala', 'GU': 'Guam', 'GW': 'Guinea-Bissau',
        'GY': 'Guyana', 'HK': 'Hong Kong', 'HM': 'Heard Island',
        'HN': 'Honduras', 'HR': 'Croatia', 'HT': 'Haiti',
        'HU': 'Hungary', 'ID': 'Indonesia', 'IE': 'Ireland',
        'IL': 'Israel', 'IM': 'Isle of Man', 'IN': 'India',
        'IO': 'British Indian Ocean Territory', 'IQ': 'Iraq', 'IR': 'Iran',
        'IS': 'Iceland', 'IT': 'Italy', 'JE': 'Jersey',
        'JM': 'Jamaica', 'JO': 'Jordan', 'JP': 'Japan',
        'KE': 'Kenya', 'KG': 'Kyrgyzstan', 'KH': 'Cambodia',
        'KI': 'Kiribati', 'KM': 'Comoros', 'KN': 'Saint Kitts and Nevis',
        'KP': 'North Korea', 'KR': 'South Korea', 'KW': 'Kuwait',
        'KY': 'Cayman Islands', 'KZ': 'Kazakhstan', 'LA': 'Laos',
        'LB': 'Lebanon', 'LC': 'Saint Lucia', 'LI': 'Liechtenstein',
        'LK': 'Sri Lanka', 'LR': 'Liberia', 'LS': 'Lesotho',
        'LT': 'Lithuania', 'LU': 'Luxembourg', 'LV': 'Latvia',
        'LY': 'Libya', 'MA': 'Morocco', 'MC': 'Monaco',
        'MD': 'Moldova', 'ME': 'Montenegro', 'MF': 'Saint Martin',
        'MG': 'Madagascar', 'MH': 'Marshall Islands', 'MK': 'North Macedonia',
        'ML': 'Mali', 'MM': 'Myanmar', 'MN': 'Mongolia',
        'MO': 'Macao', 'MP': 'Northern Mariana Islands', 'MQ': 'Martinique',
        'MR': 'Mauritania', 'MS': 'Montserrat', 'MT': 'Malta',
        'MU': 'Mauritius', 'MV': 'Maldives', 'MW': 'Malawi',
        'MX': 'Mexico', 'MY': 'Malaysia', 'MZ': 'Mozambique',
        'NA': 'Namibia', 'NC': 'New Caledonia', 'NE': 'Niger',
        'NF': 'Norfolk Island', 'NG': 'Nigeria', 'NI': 'Nicaragua',
        'NL': 'Netherlands', 'NO': 'Norway', 'NP': 'Nepal',
        'NR': 'Nauru', 'NU': 'Niue', 'NZ': 'New Zealand',
        'OM': 'Oman', 'PA': 'Panama', 'PE': 'Peru',
        'PF': 'French Polynesia', 'PG': 'Papua New Guinea', 'PH': 'Philippines',
        'PK': 'Pakistan', 'PL': 'Poland', 'PM': 'Saint Pierre and Miquelon',
        'PN': 'Pitcairn', 'PR': 'Puerto Rico', 'PS': 'Palestine',
        'PT': 'Portugal', 'PW': 'Palau', 'PY': 'Paraguay',
        'QA': 'Qatar', 'RE': 'Réunion', 'RO': 'Romania',
        'RS': 'Serbia', 'RU': 'Russia', 'RW': 'Rwanda',
        'SA': 'Saudi Arabia', 'SB': 'Solomon Islands', 'SC': 'Seychelles',
        'SD': 'Sudan', 'SE': 'Sweden', 'SG': 'Singapore',
        'SH': 'Saint Helena', 'SI': 'Slovenia', 'SJ': 'Svalbard and Jan Mayen',
        'SK': 'Slovakia', 'SL': 'Sierra Leone', 'SM': 'San Marino',
        'SN': 'Senegal', 'SO': 'Somalia', 'SR': 'Suriname',
        'SS': 'South Sudan', 'ST': 'Sao Tome and Principe', 'SV': 'El Salvador',
        'SX': 'Sint Maarten', 'SY': 'Syria', 'SZ': 'Eswatini',
        'TC': 'Turks and Caicos Islands', 'TD': 'Chad', 'TF': 'French Southern Territories',
        'TG': 'Togo', 'TH': 'Thailand', 'TJ': 'Tajikistan',
        'TK': 'Tokelau', 'TL': 'Timor-Leste', 'TM': 'Turkmenistan',
        'TN': 'Tunisia', 'TO': 'Tonga', 'TR': 'Turkey',
        'TT': 'Trinidad and Tobago', 'TV': 'Tuvalu', 'TW': 'Taiwan',
        'TZ': 'Tanzania', 'UA': 'Ukraine', 'UG': 'Uganda',
        'UM': 'United States Minor Outlying Islands', 'US': 'United States', 'UY': 'Uruguay',
        'UZ': 'Uzbekistan', 'VA': 'Vatican City', 'VC': 'Saint Vincent and the Grenadines',
        'VE': 'Venezuela', 'VG': 'British Virgin Islands', 'VI': 'U.S. Virgin Islands',
        'VN': 'Vietnam', 'VU': 'Vanuatu', 'WF': 'Wallis and Futuna',
        'WS': 'Samoa', 'YE': 'Yemen', 'YT': 'Mayotte',
        'ZA': 'South Africa', 'ZM': 'Zambia', 'ZW': 'Zimbabwe',
      };

      countryCodes.forEach((code, name) {
        batch.insert(
          'country_codes',
          {'code': code, 'name': name},
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      });

      await batch.commit(noResult: true);

      LoggingService.database('INIT', 'Initialized ${countryCodes.length} country codes');

    } catch (error, stackTrace) {
      LoggingService.error('DatabaseHelper: Failed to initialize country codes', error, stackTrace);
      // Non-critical error - continue without country name conversion
    }
  }

  /// Handle database upgrades with migration logic
  /// Rewrite `duration` as detected takeoff -> landing for flights that have
  /// detection data.
  ///
  /// Before v3 the column held the IGC header's figure while the UI displayed a
  /// separately computed takeoff-to-landing value, so every total disagreed with
  /// the rows it summarised. Making the column authoritative is what fixes the
  /// aggregates, which all sum it in SQL.
  ///
  /// Safe to re-run: `detected_takeoff_time` / `detected_landing_time` are kept,
  /// and the WHERE clause skips rows already correct. Manual flights have no
  /// detection data and are left alone.
  @visibleForTesting
  Future<void> backfillDetectedDurations(Database db) async {
    // julianday() parses the ISO8601 TEXT columns; * 1440 converts days to
    // minutes; round() before CAST stops 59.99 truncating to 59.
    const detectedMinutes = '''
      CAST(round((julianday(detected_landing_time)
                - julianday(detected_takeoff_time)) * 1440) AS INTEGER)''';

    // Landing must be after takeoff, or the arithmetic yields a negative
    // duration. TakeoffLandingDetector rejects takeoffIndex >= landingIndex so
    // this should be unreachable, but the statement rewrites a user's flight log
    // in place and an inherited invariant is a poor thing to bet that on. Rows
    // failing the check keep their existing duration.
    final skipped = Sqflite.firstIntValue(await db.rawQuery('''
      SELECT COUNT(*) FROM flights
       WHERE detected_takeoff_time IS NOT NULL
         AND detected_landing_time IS NOT NULL
         AND detected_landing_time <= detected_takeoff_time
    ''')) ?? 0;
    if (skipped > 0) {
      LoggingService.warning(
          'DatabaseHelper: $skipped flight(s) have landing at or before takeoff; '
          'duration left unchanged');
    }

    final changed = await db.rawUpdate('''
      UPDATE flights
         SET duration = $detectedMinutes
       WHERE detected_takeoff_time IS NOT NULL
         AND detected_landing_time IS NOT NULL
         AND detected_landing_time > detected_takeoff_time
         AND duration <> $detectedMinutes
    ''');

    final total = Sqflite.firstIntValue(
            await db.rawQuery('SELECT COUNT(*) FROM flights')) ??
        0;
    // Logged because this silently rewrites user data - without a count there is
    // no way to audit what the upgrade did after the fact.
    LoggingService.database(
        'MIGRATE', 'Updated duration on $changed of $total flights');
  }

  Future<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
    LoggingService.database('MIGRATE', 'Upgrading database from v$oldVersion to v$newVersion');

    try {
      // Migration from v1 to v2: Add pge_site_id foreign key
      if (oldVersion < 2) {
        LoggingService.database('MIGRATE', 'Applying migration v1 -> v2: Adding pge_site_id column');

        // Add pge_site_id column to sites table
        await db.execute('ALTER TABLE sites ADD COLUMN pge_site_id INTEGER');

        // Create index for the new foreign key column
        await db.execute('CREATE INDEX IF NOT EXISTS idx_sites_pge_site_id ON sites(pge_site_id)');

        LoggingService.database('MIGRATE', 'Successfully added pge_site_id column and index');

        // Trigger data migration to match existing sites with PGE sites
        await _migrateExistingSitesToPgeMapping(db);
      }

      // Migration from v2 to v3: duration becomes detected takeoff -> landing
      if (oldVersion < 3) {
        LoggingService.database(
            'MIGRATE', 'Applying migration v2 -> v3: duration = detected takeoff to landing');
        await backfillDetectedDurations(db);
      }

      // Migration from v3 to v4: the column never held a ParaglidingEarth id
      // once sites were federated - it holds a catalogue id, and the
      // catalogue merges several guides. The old name asserted otherwise at
      // every call site, and twice led to a catalogue id being handed to
      // ParaglidingEarth as if it were theirs, silently addressing an
      // unrelated site.
      if (oldVersion < 4) {
        LoggingService.database(
            'MIGRATE', 'Applying migration v3 -> v4: pge_site_id -> catalog_site_id');

        // Rename only if the old column is still there. Unconditionally, this
        // throws on a database where the rename has already been applied, and
        // because _onUpgrade rethrows the whole open fails - leaving an app
        // that cannot reach the user's flight log at all, on every launch.
        // A released install always still has pge_site_id, so this guard is
        // not on the user's path; it exists so that one anomalous database
        // costs a skipped statement rather than the entire log.
        final columns = await db.rawQuery('PRAGMA table_info(sites)');
        final hasOldColumn = columns.any((c) => c['name'] == 'pge_site_id');

        await db.execute('DROP INDEX IF EXISTS idx_sites_pge_site_id');
        if (hasOldColumn) {
          await db.execute('ALTER TABLE sites RENAME COLUMN pge_site_id TO catalog_site_id');
        } else {
          LoggingService.database(
              'MIGRATE', 'sites.pge_site_id already renamed; skipping the rename');
        }
        await db.execute(
            'CREATE INDEX IF NOT EXISTS idx_sites_catalog_site_id ON sites(catalog_site_id)');

        final renamed = Sqflite.firstIntValue(await db.rawQuery(
            'SELECT COUNT(*) FROM sites WHERE catalog_site_id IS NOT NULL'));
        LoggingService.database('MIGRATE', 'Renamed column; $renamed site(s) hold a link');
      }

      // Migration from v4 to v5: the link stops being the catalogue's integer
      // id and becomes the contributing guide's own key, e.g. 'pge:4632'.
      //
      // The catalogue's ids are a dense row number that tracks its producer's
      // file order, so any upstream insertion shifts every id after it. The
      // relink that fixed this ran once, on the federated changeover, and then
      // early-returned forever after - so a later rebuild left every flown
      // site pointing at whatever now held its old number. Measured: a Mt Borah
      // site kept id 17 and rendered a launch 800km away, wind and altitude
      // included. A guide's own id does not move, so nothing has to be
      // rewritten on later rebuilds.
      if (oldVersion < 5) {
        LoggingService.database(
            'MIGRATE', 'Applying migration v4 -> v5: catalog_site_id -> catalog_ref');

        final columns = await db.rawQuery('PRAGMA table_info(sites)');
        if (!columns.any((c) => c['name'] == 'catalog_ref')) {
          await db.execute('ALTER TABLE sites ADD COLUMN catalog_ref TEXT');
        }
        await db.execute('DROP INDEX IF EXISTS idx_sites_catalog_site_id');
        await db
            .execute('CREATE INDEX IF NOT EXISTS idx_sites_catalog_ref ON sites(catalog_ref)');

        // catalog_site_id is deliberately left in place rather than dropped:
        // DROP COLUMN needs SQLite 3.35, which Android below 12 does not have,
        // and rebuilding `sites` to be rid of one dead column would put the
        // user's whole flight log on the line. It is unread from here on.
        final converted = columns.any((c) => c['name'] == 'catalog_site_id')
            ? await fillCatalogRefs(db)
            : 0;

        // Relic of the relink this change removes: it recorded which generation
        // of the catalogue a database held, to keep a one-shot remap from running
        // twice. A stable key needs no generation, and nothing reads it now.
        await db.execute('DROP TABLE IF EXISTS catalog_state');

        LoggingService.database(
            'MIGRATE', 'Converted $converted site link(s) to a stable catalogue ref');
      }

      // Migration from v5 to v6: add the live-pilot watch list and positions.
      if (oldVersion < 6) {
        LoggingService.database(
            'MIGRATE', 'Applying migration v5 -> v6: adding live pilot tables');
        await createLivePilotTables(db);
      }

      LoggingService.database('MIGRATE', 'Database migration completed successfully');
    } catch (e) {
      LoggingService.error('DatabaseHelper: Database migration failed', e);
      rethrow;
    }
  }

  /// Convert `sites.catalog_site_id` integers into `sites.catalog_ref` strings,
  /// resolving each through the catalogue row it currently points at.
  ///
  /// Driven directly by `test/catalog_ref_migration_test.dart` rather than
  /// having its SQL restated there, so the test cannot drift from the migration.
  ///
  /// Three cases, and the third is the one that matters:
  ///
  ///  * the catalogue row has a `source` - take its highest-precedence token;
  ///  * it has none, so this database predates federation and the stored id
  ///    really is a ParaglidingEarth id - synthesise `pge:<id>`;
  ///  * there is no catalogue row for that id at all - leave the ref null.
  ///    A federated id is positional and overlaps PGE's id space, so guessing
  ///    would silently attach the site to an unrelated launch. The link was
  ///    already yielding no enrichment through the LEFT JOIN, so nothing is
  ///    lost by declining to guess.
  @visibleForTesting
  static Future<int> fillCatalogRefs(DatabaseExecutor db) async {
    final catalogueExists = (await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'pge_sites'",
    )).isNotEmpty;

    // The column has to be checked, not just the table. `source` is added by
    // PgeSitesDatabaseService.initializeTables, which runs *after* this - and its
    // own comment records that installs exist whose pge_sites predates that
    // column. Selecting it blindly threw on one of those, _onUpgrade rethrew, and
    // openDatabase failed: the pilot could not reach their flight log at all.
    // A table with no `source` is a pre-federation one, so falling back to no
    // source is not a degraded guess - its ids really are PGE ids.
    final hasSource = catalogueExists &&
        (await db.rawQuery('PRAGMA table_info(pge_sites)'))
            .any((column) => column['name'] == 'source');

    final sourceById = <int, String?>{};
    if (catalogueExists) {
      final rows = await db.rawQuery(
          hasSource ? 'SELECT id, source FROM pge_sites' : 'SELECT id FROM pge_sites');
      for (final row in rows) {
        sourceById[row['id'] as int] = hasSource ? row['source'] as String? : null;
      }
    }

    final linked = await db.rawQuery(
      'SELECT id, catalog_site_id FROM sites '
      'WHERE catalog_site_id IS NOT NULL AND catalog_ref IS NULL',
    );

    var converted = 0;
    var unresolved = 0;
    for (final row in linked) {
      final catalogId = row['catalog_site_id'] as int;
      final String? ref;
      if (!sourceById.containsKey(catalogId)) {
        ref = null;
      } else {
        ref = CatalogRef.fromSource(sourceById[catalogId]) ??
            CatalogRef.forPgeId(catalogId);
      }

      if (ref == null) {
        unresolved++;
        continue;
      }
      await db.update('sites', {'catalog_ref': ref},
          where: 'id = ?', whereArgs: [row['id']]);
      converted++;
    }

    LoggingService.structured('CATALOG_REF_MIGRATION', {
      'sites_linked': linked.length,
      'refs_written': converted,
      'unresolved_links_left_null': unresolved,
      'catalogue_rows_available': sourceById.length,
    });

    return converted;
  }

  /// Migrate existing sites to match with PGE sites using coordinate-based lookup
  Future<void> _migrateExistingSitesToPgeMapping(Database db) async {
    LoggingService.database('MIGRATE', 'Starting site-to-PGE mapping migration');

    try {
      // Check if PGE sites table exists and has data
      final pgeSitesExist = await db.rawQuery('''
        SELECT name FROM sqlite_master
        WHERE type='table' AND name='pge_sites'
      ''');

      if (pgeSitesExist.isEmpty) {
        LoggingService.database('MIGRATE', 'PGE sites table not found, skipping site mapping');
        return;
      }

      final pgeSitesCount = await db.rawQuery('SELECT COUNT(*) as count FROM pge_sites');
      final pgeCount = pgeSitesCount.first['count'] as int;

      if (pgeCount == 0) {
        LoggingService.database('MIGRATE', 'PGE sites table empty, skipping site mapping');
        return;
      }

      // Get all existing local sites
      final localSites = await db.query('sites', where: 'pge_site_id IS NULL');

      if (localSites.isEmpty) {
        LoggingService.database('MIGRATE', 'No local sites to migrate');
        return;
      }

      LoggingService.database('MIGRATE', 'Matching ${localSites.length} local sites with $pgeCount PGE sites');

      int matchedCount = 0;
      const double coordinateTolerance = 0.0001; // ~10m tolerance

      for (final localSite in localSites) {
        final lat = localSite['latitude'] as double;
        final lng = localSite['longitude'] as double;
        final siteId = localSite['id'] as int;

        // Find closest PGE site within tolerance
        final matches = await db.rawQuery('''
          SELECT id, latitude, longitude,
                 ABS(latitude - ?) + ABS(longitude - ?) as distance
          FROM pge_sites
          WHERE ABS(latitude - ?) < ? AND ABS(longitude - ?) < ?
          ORDER BY distance
          LIMIT 1
        ''', [lat, lng, lat, coordinateTolerance, lng, coordinateTolerance]);

        if (matches.isNotEmpty) {
          final pgeSiteId = matches.first['id'] as int;

          // Update the local site with the PGE site ID
          await db.update(
            'sites',
            {'pge_site_id': pgeSiteId},
            where: 'id = ?',
            whereArgs: [siteId],
          );

          matchedCount++;
        }
      }

      LoggingService.database('MIGRATE', 'Site mapping migration completed: $matchedCount/${localSites.length} sites matched');
    } catch (e) {
      LoggingService.error('DatabaseHelper: Site mapping migration failed', e);
      // Don't rethrow - this is a data enrichment operation, not critical
    }
  }

  /// Force recreation of the database (use when migration fails)
  Future<void> recreateDatabase() async {
    final path = await _databasePath();

    // Clear the memo before awaiting anything. While the old connection is
    // closing and the file is being removed there is no usable database, and a
    // concurrent caller must be made to open a fresh one rather than handed the
    // dying handle - that produced "Bad state: This database has already been
    // closed" on PRAGMA user_version.
    final previous = _databaseFuture;
    _databaseFuture = null;

    if (previous != null) {
      try {
        await (await previous).close();
      } catch (error, stackTrace) {
        // An open that already failed has nothing to close, and that must not
        // stop the recreate it was called to perform.
        LoggingService.error(
            'DatabaseHelper: closing the old connection failed', error, stackTrace);
      }
    }

    // An in-memory database has no file; closing it is what discards the data.
    if (path != inMemoryDatabasePath) {
      await deleteDatabase(path);
    }

    _databaseFuture = _openDatabase();
    await _databaseFuture;
  }

  /// Validate database schema to ensure all expected columns exist
  /// This provides an additional safety net beyond migrations
  Future<bool> validateDatabaseSchema() async {
    try {
      final db = await database;
      
      // Check flights table has all expected columns
      final flightColumns = await db.rawQuery("PRAGMA table_info(flights)");
      final expectedFlightColumns = {
        'id', 'date', 'launch_time', 'landing_time', 'duration',
        'launch_site_id', 'launch_latitude', 'launch_longitude', 'launch_altitude',
        'landing_latitude', 'landing_longitude', 'landing_altitude', 'landing_description',
        'max_altitude', 'max_climb_rate', 'max_sink_rate', 'max_climb_rate_5_sec', 'max_sink_rate_5_sec',
        'distance', 'straight_distance', 'fai_triangle_distance', 'fai_triangle_points',
        'wing_id', 'notes', 'track_log_path', 'original_filename', 'source',
        'timezone', 'created_at', 'updated_at',
        'max_ground_speed', 'avg_ground_speed', 'thermal_count', 'avg_thermal_strength',
        'total_time_in_thermals', 'best_thermal', 'avg_ld', 'longest_glide',
        'climb_percentage', 'gps_fix_quality', 'recording_interval',
        'takeoff_index', 'landing_index', 'detected_takeoff_time', 'detected_landing_time',
        'closing_point_index', 'closing_distance'
      };
      
      final actualFlightColumns = flightColumns.map((col) => col['name'] as String).toSet();
      final missingFlightColumns = expectedFlightColumns.difference(actualFlightColumns);
      
      if (missingFlightColumns.isNotEmpty) {
        LoggingService.error('DatabaseHelper: Missing flight columns: ${missingFlightColumns.join(', ')}');
        return false;
      }
      
      // Check sites table has all expected columns
      final siteColumns = await db.rawQuery("PRAGMA table_info(sites)");
      final expectedSiteColumns = {
        'id', 'name', 'latitude', 'longitude', 'altitude', 'country', 'custom_name', 'catalog_ref', 'is_favorite', 'created_at'
      };
      
      final actualSiteColumns = siteColumns.map((col) => col['name'] as String).toSet();
      final missingSiteColumns = expectedSiteColumns.difference(actualSiteColumns);
      
      if (missingSiteColumns.isNotEmpty) {
        LoggingService.error('DatabaseHelper: Missing site columns: ${missingSiteColumns.join(', ')}');
        return false;
      }
      
      // Check wings table has all expected columns
      final wingColumns = await db.rawQuery("PRAGMA table_info(wings)");
      final expectedWingColumns = {
        'id', 'name', 'manufacturer', 'model', 'size', 'color', 'purchase_date', 'active', 'notes', 'created_at'
      };
      
      final actualWingColumns = wingColumns.map((col) => col['name'] as String).toSet();
      final missingWingColumns = expectedWingColumns.difference(actualWingColumns);
      
      if (missingWingColumns.isNotEmpty) {
        LoggingService.error('DatabaseHelper: Missing wing columns: ${missingWingColumns.join(', ')}');
        return false;
      }
      
      // Check wing_aliases table has all expected columns
      final wingAliasColumns = await db.rawQuery("PRAGMA table_info(wing_aliases)");
      final expectedWingAliasColumns = {
        'id', 'wing_id', 'alias_name', 'created_at'
      };
      
      final actualWingAliasColumns = wingAliasColumns.map((col) => col['name'] as String).toSet();
      final missingWingAliasColumns = expectedWingAliasColumns.difference(actualWingAliasColumns);
      
      if (missingWingAliasColumns.isNotEmpty) {
        LoggingService.error('DatabaseHelper: Missing wing_aliases columns: ${missingWingAliasColumns.join(', ')}');
        return false;
      }
      
      // Check database version
      final version = await db.getVersion();
      if (version != databaseVersion) {
        LoggingService.error('DatabaseHelper: Database version mismatch. Expected: $databaseVersion, Actual: $version');
        return false;
      }
      
      LoggingService.info('DatabaseHelper: Database schema validation successful (v$version)');
      return true;
    } catch (e) {
      LoggingService.error('DatabaseHelper: Schema validation failed', e);
      return false;
    }
  }

  Future<void> close() async {
    final pending = _databaseFuture;
    if (pending == null) return;
    // Clear the field before awaiting: the getter must not hand out a handle
    // that is mid-close, and leaving it set meant every later call returned a
    // closed database ("Bad state: This database has already been closed").
    _databaseFuture = null;
    await (await pending).close();
  }
}