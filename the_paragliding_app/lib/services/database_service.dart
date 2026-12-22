import 'dart:math';

import 'package:sqflite/sqflite.dart';
import '../data/datasources/database_helper.dart';
import '../data/models/flight.dart';
import '../data/models/live_pilot_position.dart';
import '../data/models/pilot_source.dart';
import '../data/models/site.dart';
import '../data/models/tracked_pilot.dart';
import '../data/models/wing.dart';
import '../data/models/paragliding_site.dart';
import 'logging_service.dart';
import 'pge_sites_database_service.dart';

/// Unified database service combining all database operations
/// Single source of truth for all data persistence and queries
class DatabaseService {
  // Singleton pattern
  static DatabaseService? _instance;
  static DatabaseService get instance {
    _instance ??= DatabaseService._internal();
    return _instance!;
  }
  
  DatabaseService._internal();
  
  final DatabaseHelper _databaseHelper = DatabaseHelper.instance;

  // ========================================================================
  // FLIGHT OPERATIONS
  // ========================================================================
  
  /// Insert a new flight into the database
  Future<int> insertFlight(Flight flight) async {
    LoggingService.debug('DatabaseService: Inserting new flight');
    
    Database db = await _databaseHelper.database;
    var map = flight.toMap();
    map.remove('id');
    map['updated_at'] = DateTime.now().toIso8601String();
    
    try {
      final result = await db.insert('flights', map);
      LoggingService.database('INSERT', 'Successfully inserted flight with ID $result');
      return result;
    } catch (e) {
      LoggingService.error('DatabaseService: Failed to insert flight', e);
      LoggingService.debug('DatabaseService: Flight data attempted: ${map.keys.join(', ')}');
      
      throw Exception(
        'Failed to insert flight. This may indicate a database schema issue. '
        'Please restart the app to trigger database migrations, or contact support if the problem persists. '
        'Error details: $e'
      );
    }
  }

  /// Get all flights ordered by date (most recent first) with launch site names
  Future<List<Flight>> getAllFlights() async {
    final stopwatch = Stopwatch()..start();
    try {
      Database db = await _databaseHelper.database;

      final sql = '''
        SELECT f.*,
               ls.name as launch_site_name
        FROM flights f
        LEFT JOIN sites ls ON f.launch_site_id = ls.id
        ORDER BY f.date DESC, f.launch_time DESC
      ''';

      List<Map<String, dynamic>> maps = await db.rawQuery(sql);
      stopwatch.stop();

      LoggingService.databaseQuery('getAllFlights', sql, stopwatch.elapsed,
        resultCount: maps.length);

      final flights = maps.map((map) => Flight.fromMap(map)).toList();
      LoggingService.debug('DatabaseService: Retrieved ${flights.length} flights');

      return flights;
    } catch (e, stackTrace) {
      stopwatch.stop();
      LoggingService.error('DatabaseService: Failed to get all flights', e, stackTrace);
      LoggingService.database('SELECT', 'Error fetching flights after ${stopwatch.elapsedMilliseconds}ms', e);
      rethrow;
    }
  }

  /// Get all flights as raw maps for isolate processing
  Future<List<Map<String, dynamic>>> getAllFlightsRaw() async {
    Database db = await _databaseHelper.database;
    List<Map<String, dynamic>> maps = await db.rawQuery('''
      SELECT f.*, 
             ls.name as launch_site_name
      FROM flights f
      LEFT JOIN sites ls ON f.launch_site_id = ls.id
      ORDER BY f.date DESC, f.launch_time DESC
    ''');
    
    LoggingService.debug('DatabaseService: Retrieved ${maps.length} flight records');
    return maps;
  }
  
  /// Get total number of flights
  Future<int> getFlightCount() async {
    try {
      Database db = await _databaseHelper.database;
      final result = await db.rawQuery('SELECT COUNT(*) as count FROM flights');
      final count = result.first['count'] as int;

      return count;
    } catch (e, stackTrace) {
      LoggingService.error('DatabaseService: Failed to get flight count', e, stackTrace);
      LoggingService.database('SELECT', 'Error counting flights', e);
      rethrow; // Consistent with other methods - let caller handle error
    }
  }

  /// Get a specific flight by ID
  Future<Flight?> getFlight(int id) async {
    Database db = await _databaseHelper.database;
    List<Map<String, dynamic>> maps = await db.rawQuery('''
      SELECT f.*, 
             ls.name as launch_site_name
      FROM flights f
      LEFT JOIN sites ls ON f.launch_site_id = ls.id
      WHERE f.id = ?
    ''', [id]);
    
    if (maps.isNotEmpty) {
      return Flight.fromMap(maps.first);
    }
    
    return null;
  }

  /// Update an existing flight
  Future<int> updateFlight(Flight flight) async {
    try {
      Database db = await _databaseHelper.database;
      var map = flight.toMap();
      map['updated_at'] = DateTime.now().toIso8601String();

      final result = await db.update(
        'flights',
        map,
        where: 'id = ?',
        whereArgs: [flight.id],
      );

      LoggingService.database('UPDATE', 'Updated flight ${flight.id}');
      return result;
    } catch (e, stackTrace) {
      LoggingService.error('DatabaseService: Failed to update flight ${flight.id}', e, stackTrace);
      LoggingService.database('UPDATE', 'Error updating flight ${flight.id}', e);
      rethrow;
    }
  }

  /// Delete a flight by ID
  Future<int> deleteFlight(int id) async {
    try {
      Database db = await _databaseHelper.database;
      final result = await db.delete(
        'flights',
        where: 'id = ?',
        whereArgs: [id],
      );

      LoggingService.database('DELETE', 'Deleted flight $id');
      return result;
    } catch (e, stackTrace) {
      LoggingService.error('DatabaseService: Failed to delete flight $id', e, stackTrace);
      LoggingService.database('DELETE', 'Error deleting flight $id', e);
      rethrow;
    }
  }

  // ========================================================================
  // FLIGHT QUERY OPERATIONS
  // ========================================================================
  
  /// Get flights within a date range
  Future<List<Flight>> getFlightsByDateRange(DateTime start, DateTime end) async {
    
    Database db = await _databaseHelper.database;
    List<Map<String, dynamic>> maps = await db.rawQuery('''
      SELECT f.*, 
             ls.name as launch_site_name
      FROM flights f
      LEFT JOIN sites ls ON f.launch_site_id = ls.id
      WHERE f.date >= ? AND f.date <= ?
      ORDER BY f.date DESC, f.launch_time DESC
    ''', [start.toIso8601String(), end.toIso8601String()]);
    
    final flights = maps.map((map) => Flight.fromMap(map)).toList();
    LoggingService.debug('DatabaseService: Found ${flights.length} flights in date range');
    
    return flights;
  }

  /// Get all flights from a specific launch site
  Future<List<Flight>> getFlightsBySite(int siteId) async {
    LoggingService.debug('DatabaseService: Getting flights by site $siteId');
    
    Database db = await _databaseHelper.database;
    List<Map<String, dynamic>> maps = await db.rawQuery('''
      SELECT f.*, 
             ls.name as launch_site_name
      FROM flights f
      LEFT JOIN sites ls ON f.launch_site_id = ls.id
      WHERE f.launch_site_id = ?
      ORDER BY f.date DESC, f.launch_time DESC
    ''', [siteId]);
    
    final flights = maps.map((map) => Flight.fromMap(map)).toList();
    LoggingService.debug('DatabaseService: Found ${flights.length} flights for site');
    
    return flights;
  }

  /// Get flights for a site that have launch coordinates (for map display)
  Future<List<Flight>> getFlightsWithLaunchCoordinatesForSite(int siteId) async {
    LoggingService.debug('DatabaseService: Getting flights with launch coordinates for site $siteId');
    
    Database db = await _databaseHelper.database;
    List<Map<String, dynamic>> maps = await db.rawQuery('''
      SELECT f.*, 
             ls.name as launch_site_name
      FROM flights f
      LEFT JOIN sites ls ON f.launch_site_id = ls.id
      WHERE f.launch_site_id = ? 
        AND f.launch_latitude IS NOT NULL 
        AND f.launch_longitude IS NOT NULL
      ORDER BY f.date DESC, f.launch_time DESC
    ''', [siteId]);
    
    final flights = maps.map((map) => Flight.fromMap(map)).toList();
    LoggingService.debug('DatabaseService: Found ${flights.length} flights with launch coordinates for site');
    
    return flights;
  }

  /// Get all flights with launch coordinates within given bounds (for map display)
  Future<List<Flight>> getAllLaunchesInBounds({
    required double north,
    required double south,
    required double east,
    required double west,
  }) async {
    LoggingService.debug('DatabaseService: Getting all launches in bounds N:$north S:$south E:$east W:$west');
    
    Database db = await _databaseHelper.database;
    List<Map<String, dynamic>> maps = await db.rawQuery('''
      SELECT f.*, 
             ls.name as launch_site_name
      FROM flights f
      LEFT JOIN sites ls ON f.launch_site_id = ls.id
      WHERE f.launch_latitude IS NOT NULL 
        AND f.launch_longitude IS NOT NULL
        AND f.launch_latitude BETWEEN ? AND ?
        AND f.launch_longitude BETWEEN ? AND ?
      ORDER BY f.date DESC, f.launch_time DESC
    ''', [south, north, west, east]);
    
    final flights = maps.map((map) => Flight.fromMap(map)).toList();
    LoggingService.debug('DatabaseService: Found ${flights.length} launches in bounds');
    
    return flights;
  }

  /// Get all flights with a specific wing
  Future<List<Flight>> getFlightsByWing(int wingId) async {
    LoggingService.debug('DatabaseService: Getting flights by wing $wingId');
    
    Database db = await _databaseHelper.database;
    List<Map<String, dynamic>> maps = await db.rawQuery('''
      SELECT f.*, 
             ls.name as launch_site_name
      FROM flights f
      LEFT JOIN sites ls ON f.launch_site_id = ls.id
      WHERE f.wing_id = ?
      ORDER BY f.date DESC, f.launch_time DESC
    ''', [wingId]);
    
    final flights = maps.map((map) => Flight.fromMap(map)).toList();
    LoggingService.debug('DatabaseService: Found ${flights.length} flights for wing');
    
    return flights;
  }

  /// Find a flight by original filename (used for fast duplicate detection)
  Future<Flight?> findFlightByFilename(String filename) async {
    Database db = await _databaseHelper.database;
    
    List<Map<String, dynamic>> maps = await db.rawQuery('''
      SELECT f.*, 
             ls.name as launch_site_name
      FROM flights f
      LEFT JOIN sites ls ON f.launch_site_id = ls.id
      WHERE f.original_filename = ?
      LIMIT 1
    ''', [filename]);
    
    if (maps.isNotEmpty) {
      final flight = Flight.fromMap(maps.first);
      LoggingService.warning('DatabaseService: Found duplicate flight by filename: $filename (ID: ${flight.id})');
      return flight;
    }
    
    return null;
  }

  /// Find flight by date and launch time to check for duplicates during import
  Future<Flight?> findFlightByDateTime(DateTime date, String launchTime) async {
    Database db = await _databaseHelper.database;
    
    // Format date as ISO string for database comparison
    final dateStr = date.toIso8601String().split('T')[0]; // Get just the date part
    
    List<Map<String, dynamic>> maps = await db.rawQuery('''
      SELECT f.*, 
             ls.name as launch_site_name
      FROM flights f
      LEFT JOIN sites ls ON f.launch_site_id = ls.id
      WHERE DATE(f.date) = ? AND f.launch_time = ?
      LIMIT 1
    ''', [dateStr, launchTime]);
    
    if (maps.isNotEmpty) {
      final duplicate = Flight.fromMap(maps.first);
      LoggingService.warning('DatabaseService: Found duplicate flight on $dateStr at $launchTime (ID: ${duplicate.id})');
      return duplicate;
    }
    
    return null;
  }

  /// Search flights by text query (searches notes, site names, etc.)
  Future<List<Flight>> searchFlights(String query) async {
    if (query.trim().isEmpty) {
      return [];
    }
    
    LoggingService.debug('DatabaseService: Searching flights with query: $query');
    
    Database db = await _databaseHelper.database;
    final searchTerm = '%${query.toLowerCase()}%';
    
    List<Map<String, dynamic>> maps = await db.rawQuery('''
      SELECT f.*, 
             ls.name as launch_site_name
      FROM flights f
      LEFT JOIN sites ls ON f.launch_site_id = ls.id
      WHERE LOWER(f.notes) LIKE ? 
         OR LOWER(ls.name) LIKE ?
      ORDER BY f.date DESC, f.launch_time DESC
    ''', [searchTerm, searchTerm]);
    
    final flights = maps.map((map) => Flight.fromMap(map)).toList();
    LoggingService.debug('DatabaseService: Found ${flights.length} flights matching search');
    
    return flights;
  }

  /// Get total count of flights
  Future<int> getTotalFlightCount() async {
    Database db = await _databaseHelper.database;
    List<Map<String, dynamic>> result = await db.rawQuery(
      'SELECT COUNT(*) as count FROM flights'
    );
    return result.first['count'] as int;
  }

  // ========================================================================
  // FLIGHT STATISTICS OPERATIONS
  // ========================================================================
  
  /// Helper method to build date filtering WHERE clause and arguments
  /// Returns a tuple of (whereClause, whereArgs)
  (String, List<dynamic>) _buildDateFilter(DateTime? startDate, DateTime? endDate, {String? tablePrefix}) {
    String whereClause = '';
    List<dynamic> whereArgs = [];
    
    if (startDate != null || endDate != null) {
      final prefix = tablePrefix != null ? '$tablePrefix.' : '';
      whereClause = 'WHERE ';
      
      if (startDate != null) {
        whereClause += '${prefix}date >= ?';
        whereArgs.add(startDate.toIso8601String().split('T')[0]);
      }
      
      if (endDate != null) {
        if (startDate != null) whereClause += ' AND ';
        whereClause += '${prefix}date <= ?';
        whereArgs.add(endDate.toIso8601String().split('T')[0]);
      }
    }
    
    return (whereClause, whereArgs);
  }
  
  /// Helper method to add date filtering to existing WHERE clause
  /// Returns updated (whereClause, whereArgs)
  (String, List<dynamic>) _addDateFilter(String existingWhereClause, List<dynamic> existingWhereArgs, 
      DateTime? startDate, DateTime? endDate, {String? tablePrefix}) {
    if (startDate == null && endDate == null) {
      return (existingWhereClause, existingWhereArgs);
    }
    
    final prefix = tablePrefix != null ? '$tablePrefix.' : '';
    String whereClause = existingWhereClause;
    List<dynamic> whereArgs = List.from(existingWhereArgs);
    
    if (startDate != null) {
      whereClause += ' AND ${prefix}date >= ?';
      whereArgs.add(startDate.toIso8601String().split('T')[0]);
    }
    
    if (endDate != null) {
      whereClause += ' AND ${prefix}date <= ?';
      whereArgs.add(endDate.toIso8601String().split('T')[0]);
    }
    
    return (whereClause, whereArgs);
  }
  
  /// Get flight statistics grouped by year
  Future<List<Map<String, dynamic>>> getYearlyStatistics({DateTime? startDate, DateTime? endDate}) async {
    final stopwatch = Stopwatch()..start();
    LoggingService.debug('DatabaseService: Getting yearly statistics');
    
    Database db = await _databaseHelper.database;
    
    final (whereClause, whereArgs) = _buildDateFilter(startDate, endDate);
    
    List<Map<String, dynamic>> results = await db.rawQuery('''
      SELECT 
        CAST(strftime('%Y', date) AS INTEGER) as year,
        COUNT(*) as flight_count,
        SUM(duration) as total_minutes,
        MAX(max_altitude) as max_altitude,
        AVG(duration) as avg_duration,
        AVG(max_altitude) as avg_altitude
      FROM flights
      $whereClause
      GROUP BY year
      ORDER BY year DESC
    ''', whereArgs);
    
    stopwatch.stop();
    LoggingService.debug('DatabaseService: Yearly statistics query completed in ${stopwatch.elapsedMilliseconds}ms');
    
    final yearlyStats = results.map((row) {
      final totalMinutes = (row['total_minutes'] as int?) ?? 0;
      return {
        'year': row['year'],
        'flight_count': row['flight_count'] ?? 0,
        'total_hours': totalMinutes / 60.0,
        'max_altitude': row['max_altitude'] ?? 0,
        'avg_duration': (row['avg_duration'] as double?) ?? 0.0,
        'avg_altitude': (row['avg_altitude'] as double?) ?? 0.0,
      };
    }).toList();
    
    LoggingService.info('DatabaseService: Generated statistics for ${yearlyStats.length} years');
    return yearlyStats;
  }

  /// Get flight hours grouped by year (simplified version for charts)
  Future<Map<int, double>> getFlightHoursByYear() async {
    LoggingService.debug('DatabaseService: Getting flight hours by year');
    
    Database db = await _databaseHelper.database;
    
    List<Map<String, dynamic>> results = await db.rawQuery('''
      SELECT 
        CAST(strftime('%Y', date) AS INTEGER) as year,
        SUM(duration) as total_minutes
      FROM flights
      GROUP BY year
      ORDER BY year DESC
    ''');
    
    Map<int, double> hoursByYear = {};
    for (final row in results) {
      final year = row['year'] as int;
      final minutes = (row['total_minutes'] as int?) ?? 0;
      hoursByYear[year] = minutes / 60.0;
    }
    
    LoggingService.debug('DatabaseService: Retrieved flight hours for ${hoursByYear.length} years');
    return hoursByYear;
  }

  /// Get statistics for wings grouped by manufacturer, model, and size
  Future<List<Map<String, dynamic>>> getWingStatistics({DateTime? startDate, DateTime? endDate}) async {
    final stopwatch = Stopwatch()..start();
    LoggingService.debug('DatabaseService: Getting wing statistics');
    
    Database db = await _databaseHelper.database;
    
    final (whereClause, whereArgs) = _addDateFilter('WHERE w.active = 1', [], startDate, endDate, tablePrefix: 'f');
    
    List<Map<String, dynamic>> results = await db.rawQuery('''
      SELECT 
        CASE 
          WHEN w.manufacturer IS NOT NULL OR w.model IS NOT NULL THEN
            TRIM(
              COALESCE(w.manufacturer, '') || 
              CASE WHEN w.model IS NOT NULL THEN ' ' || w.model ELSE '' END
            )
          ELSE MIN(w.name)
        END as name,
        w.manufacturer,
        w.model,
        w.size,
        COUNT(DISTINCT w.id) as wing_count,
        COUNT(f.id) as flight_count,
        SUM(f.duration) as total_duration,
        MAX(f.max_altitude) as max_altitude,
        AVG(f.duration) as avg_duration
      FROM wings w
      LEFT JOIN flights f ON f.wing_id = w.id
      $whereClause
      GROUP BY w.manufacturer, w.model, w.size
      ORDER BY flight_count DESC
    ''', whereArgs);
    
    stopwatch.stop();
    LoggingService.debug('DatabaseService: Wing statistics query completed in ${stopwatch.elapsedMilliseconds}ms');
    
    // Convert duration from minutes to hours
    final wingStats = results.map((row) {
      final totalMinutes = (row['total_duration'] as int?) ?? 0;
      return {
        ...row,
        'total_hours': totalMinutes / 60.0,
      };
    }).toList();
    
    LoggingService.debug('DatabaseService: Generated statistics for ${wingStats.length} wings');
    return wingStats;
  }

  /// Get statistics for sites
  Future<List<Map<String, dynamic>>> getSiteStatistics({DateTime? startDate, DateTime? endDate}) async {
    final stopwatch = Stopwatch()..start();
    LoggingService.debug('DatabaseService: Getting site statistics');
    
    Database db = await _databaseHelper.database;
    
    final (whereClause, whereArgs) = _buildDateFilter(startDate, endDate, tablePrefix: 'f');
    
    List<Map<String, dynamic>> results = await db.rawQuery('''
      SELECT 
        s.id,
        s.name,
        s.country,
        COUNT(f.id) as flight_count,
        SUM(f.duration) as total_duration,
        MAX(f.max_altitude) as max_altitude,
        AVG(f.duration) as avg_duration
      FROM sites s
      INNER JOIN flights f ON f.launch_site_id = s.id
      $whereClause
      GROUP BY s.id
      HAVING COUNT(f.id) > 0
      ORDER BY flight_count DESC
    ''', whereArgs);
    
    stopwatch.stop();
    LoggingService.debug('DatabaseService: Site statistics query completed in ${stopwatch.elapsedMilliseconds}ms');
    
    // Convert duration from minutes to hours
    final siteStats = results.map((row) {
      final totalMinutes = (row['total_duration'] as int?) ?? 0;
      return {
        ...row,
        'total_hours': totalMinutes / 60.0,
      };
    }).toList();
    
    LoggingService.debug('DatabaseService: Generated statistics for ${siteStats.length} sites with flights');
    return siteStats;
  }

  // ========================================================================
  // SITE OPERATIONS
  // ========================================================================
  
  Future<int> insertSite(Site site) async {
    try {
      Database db = await _databaseHelper.database;
      var map = site.toMap();
      map.remove('id');
      final result = await db.insert('sites', map);
      LoggingService.database('INSERT', 'Successfully inserted site with ID $result');
      return result;
    } catch (e, stackTrace) {
      LoggingService.error('DatabaseService: Failed to insert site', e, stackTrace);
      LoggingService.database('INSERT', 'Error inserting site: ${site.name}', e);
      rethrow;
    }
  }

  Future<List<Site>> getAllSites() async {
    Database db = await _databaseHelper.database;
    List<Map<String, dynamic>> maps = await db.query(
      'sites',
      orderBy: 'name ASC',
    );
    return List.generate(maps.length, (i) => Site.fromMap(maps[i]));
  }

  /// Optimized method to get sites with flight counts in a single query
  /// Uses LEFT JOIN to avoid N+1 query problem
  Future<Map<Site, int>> getSitesInBoundsWithFlightCounts({
    required double north,
    required double south,
    required double east,
    required double west,
  }) async {
    Database db = await _databaseHelper.database;

    // Handle date line crossing
    String longitudeCondition;
    List<dynamic> whereArgs;

    if (west > east) {
      // Crosses date line
      longitudeCondition = '(s.longitude >= ? OR s.longitude <= ?)';
      whereArgs = [south, north, west, east];
    } else {
      // Normal case
      longitudeCondition = '(s.longitude >= ? AND s.longitude <= ?)';
      whereArgs = [south, north, west, east];
    }

    // Use raw query with LEFT JOINs to get sites, flight counts, and country names in one query
    final query = '''
      SELECT
        s.*,
        COALESCE(cc.name, s.country) as country_name,
        COUNT(f.id) as flight_count
      FROM sites s
      LEFT JOIN flights f ON s.id = f.launch_site_id
      LEFT JOIN country_codes cc ON UPPER(s.country) = cc.code
      WHERE s.latitude >= ? AND s.latitude <= ? AND $longitudeCondition
      GROUP BY s.id
      ORDER BY s.name ASC
    ''';

    final stopwatch = Stopwatch()..start();
    List<Map<String, dynamic>> results = await db.rawQuery(query, whereArgs);
    stopwatch.stop();

    final sitesWithCounts = <Site, int>{};
    for (final row in results) {
      // Extract site data (remove the flight_count and country_name fields)
      final siteMap = Map<String, dynamic>.from(row)
        ..remove('flight_count')
        ..remove('country_name');

      // Use country_name if available, otherwise use the original country code
      if (row['country_name'] != null) {
        siteMap['country'] = row['country_name'];
      }

      final site = Site.fromMap(siteMap);
      final flightCount = row['flight_count'] as int? ?? 0;
      sitesWithCounts[site] = flightCount;
    }

    LoggingService.performance(
      'Optimized sites query',
      Duration(milliseconds: stopwatch.elapsedMilliseconds),
      'Found ${sitesWithCounts.length} sites with flight counts in single query',
    );

    return sitesWithCounts;
  }

  /// Get local sites enriched with PGE data via FK JOIN
  /// Returns ParaglidingSite objects combining local and PGE data
  Future<List<ParaglidingSite>> getLocalSitesWithPgeDataInBounds({
    required double north,
    required double south,
    required double east,
    required double west,
  }) async {
    final stopwatch = Stopwatch()..start();
    Database db = await _databaseHelper.database;

    // Handle date line crossing
    String longitudeCondition;
    List<dynamic> whereArgs;
    if (west > east) {
      // Crosses date line
      longitudeCondition = '(s.longitude >= ? OR s.longitude <= ?)';
      whereArgs = [south, north, west, east];
    } else {
      // Normal case
      longitudeCondition = '(s.longitude >= ? AND s.longitude <= ?)';
      whereArgs = [south, north, west, east];
    }

    // JOIN query to get local sites with PGE data via FK
    // Note: pge_sites table only has basic fields, not description/rating/etc from API
    final results = await db.rawQuery('''
      SELECT
        s.*,
        COUNT(f.id) as flight_count,
        pge.wind_n, pge.wind_ne, pge.wind_e, pge.wind_se,
        pge.wind_s, pge.wind_sw, pge.wind_w, pge.wind_nw, pge.site_type,
        pge.altitude as pge_altitude,
        pge.country as pge_country,
        pge.source as pge_source,
        pge.closed as pge_closed,
        pge.site_group as pge_site_group,
        pge.primary_source as pge_primary_source
      FROM sites s
      LEFT JOIN pge_sites pge ON s.catalog_ref = pge.ref
      LEFT JOIN flights f ON f.launch_site_id = s.id
      WHERE s.latitude >= ? AND s.latitude <= ?
      AND $longitudeCondition
      GROUP BY s.id
    ''', whereArgs);

    // Convert results to ParaglidingSite objects
    final sites = <ParaglidingSite>[];
    for (final row in results) {
      final windDirections = ParaglidingSite.windDirectionsFrom(row);

      sites.add(ParaglidingSite(
        id: row['id'] as int?,
        name: row['name'] as String,
        latitude: (row['latitude'] as num).toDouble(),
        longitude: (row['longitude'] as num).toDouble(),
        altitude: (row['altitude'] as num?)?.toInt() ?? (row['pge_altitude'] as num?)?.toInt(),
        country: (row['country'] ?? row['pge_country']) as String?,
        // Null for a flown site with no catalogue row, and for rows that
        // predate the column - both are launches.
        siteType: (row['site_type'] as String?) ?? 'launch',
        windDirections: windDirections,
        description: null,  // Not available in local PGE DB
        rating: null,  // Not available in local PGE DB
        region: null,  // Not available in local PGE DB
        flightCount: row['flight_count'] as int? ?? 0,
        isFromLocalDb: true,
        catalogRef: row['catalog_ref'] as String?,  // Foreign key to PGE sites
        // Which guides describe this launch. Without it a flown site opens
        // with a single unnamed tab, even where several guides cover it -
        // this query lists its columns explicitly, so a new one has to be
        // added here as well as to the catalogue.
        source: row['pge_source'] as String?,
        closed: row['pge_closed'] as String?,
        // Which site this launch belongs to, and which guide supplied the
        // record. Both were missing, and both are visible on the site page: no
        // site_group means the landings join finds nothing, so a flown site
        // showed no landing area and no height-above-landing, and no
        // primary_source means the guide tab says the catalogue never recorded
        // which guide won. A live-PGE fallback used to hide the first of those;
        // the header reads only the catalogue now, so the gap is on screen.
        siteGroup: row['pge_site_group'] as String?,
        primarySource: row['pge_primary_source'] as String?,
      ));
    }

    stopwatch.stop();
    LoggingService.performance(
      'Local sites with PGE JOIN',
      stopwatch.elapsed,
      'Found ${sites.length} sites'
    );

    return sites;
  }

  Future<Site?> getSite(int id) async {
    Database db = await _databaseHelper.database;

    // Use JOIN to get country name conversion
    final results = await db.rawQuery('''
      SELECT
        s.*,
        COALESCE(cc.name, s.country) as country_name
      FROM sites s
      LEFT JOIN country_codes cc ON UPPER(s.country) = cc.code
      WHERE s.id = ?
    ''', [id]);

    if (results.isNotEmpty) {
      final row = results.first;
      final siteMap = Map<String, dynamic>.from(row)
        ..remove('country_name');

      // Use country_name if available
      if (row['country_name'] != null) {
        siteMap['country'] = row['country_name'];
      }

      return Site.fromMap(siteMap);
    }
    return null;
  }

  Future<int> updateSite(Site site) async {
    Database db = await _databaseHelper.database;
    return await db.update(
      'sites',
      site.toMap(),
      where: 'id = ?',
      whereArgs: [site.id],
    );
  }

  Future<int> deleteSite(int id) async {
    Database db = await _databaseHelper.database;
    return await db.delete(
      'sites',
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  /// Bulk update multiple flights to assign them to a new site
  Future<void> bulkUpdateFlightSites(List<int> flightIds, int newSiteId) async {
    if (flightIds.isEmpty) return;
    
    Database db = await _databaseHelper.database;
    
    // Use a batch for efficiency
    final batch = db.batch();
    for (final flightId in flightIds) {
      batch.update(
        'flights',
        {'launch_site_id': newSiteId},
        where: 'id = ?',
        whereArgs: [flightId],
      );
    }
    
    await batch.commit();
    LoggingService.debug('DatabaseService: Bulk updated ${flightIds.length} flights to site $newSiteId');
  }

  /// Reassign all flights from one site to another
  /// Returns the number of flights updated
  Future<int> reassignFlights(int fromSiteId, int toSiteId) async {
    Database db = await _databaseHelper.database;
    LoggingService.info('DatabaseService: Reassigning flights from site $fromSiteId to site $toSiteId');
    
    // Update all flights that reference the old site
    final result = await db.update(
      'flights',
      {'launch_site_id': toSiteId},
      where: 'launch_site_id = ?',
      whereArgs: [fromSiteId],
    );
    
    LoggingService.info('DatabaseService: Reassigned $result flights');
    return result;
  }

  /// Count flights for a specific site
  Future<int> getFlightCountForSite(int siteId) async {
    Database db = await _databaseHelper.database;
    final result = await db.rawQuery('''
      SELECT COUNT(*) as count
      FROM flights
      WHERE launch_site_id = ?
    ''', [siteId]);
    
    return result.first['count'] as int? ?? 0;
  }

  /// How close an existing site must be to count as the same launch.
  ///
  /// This was 0.01 degrees - about 1.1km - and returned whichever row SQLite
  /// happened to list first. That is far wider than the spacing between real
  /// launches: Mt Borah's four sit 180m to 1km apart. So an import that had
  /// correctly matched the east launch handed those coordinates to
  /// [findOrCreateSite], got the *west* site row back, and filed the flight
  /// there - which is how 17 flights across four launches ended up on one.
  ///
  /// 100m is tight enough to tell neighbouring launches apart and still
  /// forgiving of the gap between a pilot's own pin and a given takeoff fix.
  static const double siteMatchRadiusMeters = 100;

  /// The nearest flown site within [radiusMeters], or null.
  ///
  /// Nearest rather than first-found: with a tight radius a first-found match
  /// is arbitrary whenever two sites are both in range.
  Future<Site?> findSiteByCoordinates(double latitude, double longitude,
      {double radiusMeters = siteMatchRadiusMeters}) async {
    Database db = await _databaseHelper.database;

    // Bounding box first so SQLite can use the lat/lon index, then exact
    // distance on the few rows that survive. A degree of longitude shrinks
    // towards the poles, so the box is widened by latitude.
    final latDelta = radiusMeters / 111320.0;
    final cosLat = cos(latitude * pi / 180).abs();
    final lonDelta =
        cosLat < 0.000001 ? 180.0 : radiusMeters / (111320.0 * cosLat);

    List<Map<String, dynamic>> maps = await db.query(
      'sites',
      where: 'latitude BETWEEN ? AND ? AND longitude BETWEEN ? AND ?',
      whereArgs: [
        latitude - latDelta,
        latitude + latDelta,
        longitude - lonDelta,
        longitude + lonDelta,
      ],
    );

    Site? nearest;
    double nearestDistance = double.infinity;
    for (final map in maps) {
      final site = Site.fromMap(map);
      final distance =
          _distanceMeters(latitude, longitude, site.latitude, site.longitude);
      if (distance <= radiusMeters && distance < nearestDistance) {
        nearestDistance = distance;
        nearest = site;
      }
    }
    return nearest;
  }

  /// The flown site linked to [catalogRef], or null.
  ///
  /// A catalogue id names one launch exactly, where coordinates can only
  /// approximate it.
  Future<Site?> findSiteByCatalogId(String catalogRef) async {
    Database db = await _databaseHelper.database;
    final maps = await db.query(
      'sites',
      where: 'catalog_ref = ?',
      whereArgs: [catalogRef],
      limit: 1,
    );
    return maps.isEmpty ? null : Site.fromMap(maps.first);
  }

  /// Great-circle distance in metres.
  double _distanceMeters(double lat1, double lon1, double lat2, double lon2) {
    const earthRadius = 6371000.0;
    final dLat = (lat2 - lat1) * pi / 180;
    final dLon = (lon2 - lon1) * pi / 180;
    final a = sin(dLat / 2) * sin(dLat / 2) +
        cos(lat1 * pi / 180) *
            cos(lat2 * pi / 180) *
            sin(dLon / 2) *
            sin(dLon / 2);
    return 2 * earthRadius * asin(sqrt(a));
  }

  Future<List<Site>> searchSites(String query) async {
    Database db = await _databaseHelper.database;
    List<Map<String, dynamic>> maps = await db.query(
      'sites',
      where: 'name LIKE ?',
      whereArgs: ['%$query%'],
      orderBy: 'name ASC',
    );
    return List.generate(maps.length, (i) => Site.fromMap(maps[i]));
  }

  Future<bool> canDeleteSite(int siteId) async {
    Database db = await _databaseHelper.database;
    List<Map<String, dynamic>> result = await db.rawQuery(
      'SELECT COUNT(*) as count FROM flights WHERE launch_site_id = ?',
      [siteId],
    );
    return result.first['count'] == 0;
  }

  Future<Site> findOrCreateSite({
    required double latitude,
    required double longitude,
    String? name,
    double? altitude,
    String? country,
    String? catalogRef,
  }) async {
    // Identity before proximity. A catalogue id names one launch exactly; the
    // coordinate fallback below can only approximate it, and gets the answer
    // wrong wherever two launches share a hill.
    if (catalogRef != null) {
      final linkedSite = await findSiteByCatalogId(catalogRef);
      if (linkedSite != null) {
        return linkedSite;
      }
    }

    // No link to go on: the nearest site within siteMatchRadiusMeters. This is
    // what catches a launch the pilot already flies but whose row predates
    // catalogue linking.
    Site? existingSite = await findSiteByCoordinates(latitude, longitude);
    if (existingSite != null) {
      return existingSite;
    }

    // If name is "Unknown", make it unique
    String finalName = name ?? 'Site at ${latitude.toStringAsFixed(4)}, ${longitude.toStringAsFixed(4)}';
    if (finalName == 'Unknown') {
      // Count existing Unknown sites
      Database db = await _databaseHelper.database;
      final result = await db.rawQuery(
        "SELECT COUNT(*) as count FROM sites WHERE name LIKE 'Unknown%'"
      );
      final count = result.first['count'] as int;
      finalName = 'Unknown ${count + 1}';
      LoggingService.info('DatabaseService: Creating unique site name: "$finalName"');
    }
    
    // Create new site
    // Use provided catalogRef or try to find a matching PGE site
    String? finalCatalogRef = catalogRef;
    if (finalCatalogRef == null) {
      try {
        // Launches only, by the default on findNearestSite. This writes
        // `sites.catalog_ref`, which is durable and never re-derived: a landing
        // linked here would give that site the wrong wind rose and altitude for
        // good, and the pilot has no way to see why.
        final pgeSite = await PgeSitesDatabaseService.instance.findNearestSite(
          latitude: latitude,
          longitude: longitude,
          maxDistanceKm: 0.1, // 100m tolerance for automatic linking
        );
        finalCatalogRef = pgeSite?.catalogRef;
      } catch (e) {
        LoggingService.debug('Failed to find matching PGE site: $e');
        // Continue without PGE link
      }
    }

    final newSite = Site(
      latitude: latitude,
      longitude: longitude,
      name: finalName,
      altitude: altitude,
      country: country,
      catalogRef: finalCatalogRef,
    );

    final id = await insertSite(newSite);
    final createdSite = newSite.copyWith(id: id);

    if (finalCatalogRef != null) {
      LoggingService.info('DatabaseService: Created site "$finalName" linked to catalogue entry: $finalCatalogRef');
    }

    return createdSite;
  }

  Future<List<Site>> getSitesWithFlightCounts() async {
    Database db = await _databaseHelper.database;
    
    List<Map<String, dynamic>> maps = await db.rawQuery('''
      SELECT s.*, COUNT(f.id) as flight_count
      FROM sites s
      LEFT JOIN flights f ON f.launch_site_id = s.id
      GROUP BY s.id
      ORDER BY s.name ASC
    ''');
    
    return maps.map((map) {
      final site = Site.fromMap(map);
      // Add flight count as a transient property (not persisted)
      return site;
    }).toList();
  }

  /// Get all sites that have been used in flights (for personalized fallback)
  /// Returns sites ordered by usage frequency (most used first)
  Future<List<Site>> getSitesUsedInFlights() async {
    Database db = await _databaseHelper.database;

    // Query to get all launch sites used in flights, with usage count for ordering
    // Note: We only track launch sites now, not landing sites (which are stored as coordinates)
    List<Map<String, dynamic>> maps = await db.rawQuery('''
      SELECT
        sites.*,
        (
          SELECT COUNT(*) FROM flights
          WHERE flights.launch_site_id = sites.id
        ) as usage_count
      FROM sites
      WHERE EXISTS (
        SELECT 1 FROM flights WHERE flights.launch_site_id = sites.id
      )
      ORDER BY usage_count DESC, sites.name ASC
    ''');

    return List.generate(maps.length, (i) => Site.fromMap(maps[i]));
  }

  /// Link a local site with a PGE site using foreign key relationship
  /// This replaces the need for runtime coordinate-based matching
  Future<bool> linkSiteWithPgeSite(int localSiteId, String catalogRef) async {
    try {
      Database db = await _databaseHelper.database;

      final result = await db.update(
        'sites',
        {'catalog_ref': catalogRef},
        where: 'id = ?',
        whereArgs: [localSiteId],
      );

      if (result > 0) {
        LoggingService.info('DatabaseService: Linked site $localSiteId with PGE site $catalogRef');
        return true;
      } else {
        LoggingService.warning('DatabaseService: Failed to link site $localSiteId - site not found');
        return false;
      }
    } catch (e) {
      LoggingService.error('DatabaseService: Error linking site with PGE site', e);
      return false;
    }
  }

  /// Get sites with their linked PGE site information
  /// Uses JOIN to efficiently combine local and PGE site data
  Future<List<Map<String, dynamic>>> getSitesWithPgeInfo() async {
    Database db = await _databaseHelper.database;

    List<Map<String, dynamic>> maps = await db.rawQuery('''
      SELECT s.*,
             p.name as pge_name,
             p.wind_n, p.wind_ne, p.wind_e, p.wind_se,
             p.wind_s, p.wind_sw, p.wind_w, p.wind_nw,
             p.source as pge_source,
             p.closed as pge_closed,
             COUNT(f.id) as flight_count
      FROM sites s
      LEFT JOIN pge_sites p ON s.catalog_ref = p.ref
      LEFT JOIN flights f ON f.launch_site_id = s.id
      GROUP BY s.id
      ORDER BY s.name ASC
    ''');

    return maps;
  }

  // ========================================================================
  // WING OPERATIONS
  // ========================================================================
  
  Future<int> insertWing(Wing wing) async {
    Database db = await _databaseHelper.database;
    var map = wing.toMap();
    map.remove('id');
    return await db.insert('wings', map);
  }

  Future<List<Wing>> getAllWings() async {
    Database db = await _databaseHelper.database;
    List<Map<String, dynamic>> maps = await db.query(
      'wings',
      orderBy: 'active DESC, name ASC',
    );
    return List.generate(maps.length, (i) => Wing.fromMap(maps[i]));
  }

  Future<List<Wing>> getActiveWings() async {
    Database db = await _databaseHelper.database;
    List<Map<String, dynamic>> maps = await db.query(
      'wings',
      where: 'active = ?',
      whereArgs: [1],
      orderBy: 'name ASC',
    );
    return List.generate(maps.length, (i) => Wing.fromMap(maps[i]));
  }

  Future<Wing?> getWing(int id) async {
    Database db = await _databaseHelper.database;
    List<Map<String, dynamic>> maps = await db.query(
      'wings',
      where: 'id = ?',
      whereArgs: [id],
    );
    if (maps.isNotEmpty) {
      return Wing.fromMap(maps.first);
    }
    return null;
  }

  Future<int> updateWing(Wing wing) async {
    Database db = await _databaseHelper.database;
    return await db.update(
      'wings',
      wing.toMap(),
      where: 'id = ?',
      whereArgs: [wing.id],
    );
  }

  Future<int> deleteWing(int id) async {
    Database db = await _databaseHelper.database;
    return await db.delete(
      'wings',
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<int> deactivateWing(int id) async {
    Database db = await _databaseHelper.database;
    return await db.update(
      'wings',
      {'active': 0},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  // ========================================================================
  // WING ALIAS OPERATIONS
  // ========================================================================
  
  /// Add an alias for a wing
  Future<void> addWingAlias(int wingId, String aliasName) async {
    Database db = await _databaseHelper.database;
    await db.insert('wing_aliases', {
      'wing_id': wingId,
      'alias_name': aliasName.trim(),
    });
    LoggingService.debug('DatabaseService: Added alias "$aliasName" for wing $wingId');
  }
  
  /// Get all aliases for a wing
  Future<List<String>> getWingAliases(int wingId) async {
    Database db = await _databaseHelper.database;
    final results = await db.query(
      'wing_aliases',
      where: 'wing_id = ?',
      whereArgs: [wingId],
      orderBy: 'alias_name ASC',
    );
    return results.map((row) => row['alias_name'] as String).toList();
  }
  
  /// Remove an alias
  Future<void> removeWingAlias(int wingId, String aliasName) async {
    Database db = await _databaseHelper.database;
    await db.delete(
      'wing_aliases',
      where: 'wing_id = ? AND alias_name = ?',
      whereArgs: [wingId, aliasName],
    );
    LoggingService.debug('DatabaseService: Removed alias "$aliasName" from wing $wingId');
  }
  
  /// Find wing by name or alias
  Future<Wing?> findWingByNameOrAlias(String name) async {
    Database db = await _databaseHelper.database;
    final trimmedName = name.trim();
    
    // First check primary wing names
    var results = await db.query(
      'wings',
      where: 'LOWER(name) = LOWER(?)',
      whereArgs: [trimmedName],
      limit: 1,
    );
    
    if (results.isNotEmpty) {
      return Wing.fromMap(results.first);
    }
    
    // Then check aliases
    results = await db.rawQuery('''
      SELECT w.* FROM wings w
      JOIN wing_aliases wa ON w.id = wa.wing_id
      WHERE LOWER(wa.alias_name) = LOWER(?)
      LIMIT 1
    ''', [trimmedName]);
    
    if (results.isNotEmpty) {
      return Wing.fromMap(results.first);
    }
    
    return null;
  }
  
  /// Merge multiple wings into one primary wing
  Future<void> mergeWings(int primaryWingId, List<int> wingIdsToMerge) async {
    Database db = await _databaseHelper.database;
    
    // Start a transaction for data integrity
    await db.transaction((txn) async {
      // Get the wings being merged for alias creation
      final wingsToMerge = await txn.query(
        'wings',
        where: 'id IN (${wingIdsToMerge.map((_) => '?').join(',')})',
        whereArgs: wingIdsToMerge,
      );
      
      // Update all flights to use the primary wing
      for (int wingId in wingIdsToMerge) {
        await txn.update(
          'flights',
          {'wing_id': primaryWingId},
          where: 'wing_id = ?',
          whereArgs: [wingId],
        );
        
        // Copy any aliases from merged wing to primary wing
        final aliases = await txn.query(
          'wing_aliases',
          where: 'wing_id = ?',
          whereArgs: [wingId],
        );
        
        for (var alias in aliases) {
          try {
            await txn.insert('wing_aliases', {
              'wing_id': primaryWingId,
              'alias_name': alias['alias_name'],
            });
          } catch (e) {
            // Ignore duplicate alias errors
            LoggingService.debug('Skipping duplicate alias: ${alias['alias_name']}');
          }
        }
      }
      
      // Add the merged wing names as aliases for the primary wing
      for (var wing in wingsToMerge) {
        final wingName = wing['name'] as String;
        try {
          await txn.insert('wing_aliases', {
            'wing_id': primaryWingId,
            'alias_name': wingName,
          });
        } catch (e) {
          // Ignore if this name is already an alias
          LoggingService.debug('Skipping duplicate alias: $wingName');
        }
      }
      
      // Delete the merged wings
      for (int wingId in wingIdsToMerge) {
        await txn.delete(
          'wings',
          where: 'id = ?',
          whereArgs: [wingId],
        );
      }
    });
    
    LoggingService.info('DatabaseService: Merged ${wingIdsToMerge.length} wings into wing $primaryWingId');
  }
  
  /// Get statistics about wings that could be merged
  Future<Map<String, List<Wing>>> findPotentialDuplicateWings() async {
    final wings = await getAllWings();
    
    Map<String, List<Wing>> potentialDuplicates = {};
    
    for (var wing in wings) {
      // Extract potential base name (remove common variations)
      String baseName = wing.name
          .toLowerCase()
          .replaceAll(RegExp(r'[^a-z0-9\s]'), '') // Remove special chars
          .replaceAll(RegExp(r'\s+'), ' ') // Normalize spaces
          .trim();
      
      // Also try with manufacturer + model if available
      if (wing.manufacturer != null && wing.model != null) {
        String fullName = '${wing.manufacturer} ${wing.model}'
            .toLowerCase()
            .replaceAll(RegExp(r'[^a-z0-9\s]'), '')
            .replaceAll(RegExp(r'\s+'), ' ')
            .trim();
        
        if (!potentialDuplicates.containsKey(fullName)) {
          potentialDuplicates[fullName] = [];
        }
        potentialDuplicates[fullName]!.add(wing);
      }
      
      // Group by base name
      if (!potentialDuplicates.containsKey(baseName)) {
        potentialDuplicates[baseName] = [];
      }
      potentialDuplicates[baseName]!.add(wing);
    }
    
    // Filter out groups with only one wing
    potentialDuplicates.removeWhere((key, value) => value.length <= 1);
    
    return potentialDuplicates;
  }

  Future<bool> canDeleteWing(int wingId) async {
    Database db = await _databaseHelper.database;
    List<Map<String, dynamic>> result = await db.rawQuery(
      'SELECT COUNT(*) as count FROM flights WHERE wing_id = ?',
      [wingId],
    );
    return result.first['count'] == 0;
  }

  Future<Map<String, dynamic>> getWingStatisticsById(int wingId) async {
    Database db = await _databaseHelper.database;
    
    List<Map<String, dynamic>> countResult = await db.rawQuery(
      'SELECT COUNT(*) as total_flights FROM flights WHERE wing_id = ?',
      [wingId],
    );
    
    List<Map<String, dynamic>> durationResult = await db.rawQuery(
      'SELECT SUM(duration) as total_duration FROM flights WHERE wing_id = ?',
      [wingId],
    );
    
    return {
      'totalFlights': countResult.first['total_flights'] ?? 0,
      'totalDuration': durationResult.first['total_duration'] ?? 0,
    };
  }

  Future<Wing> findOrCreateWing({
    required String manufacturer,
    required String model,
    String? size,
    String? color,
    bool active = true,
  }) async {
    // Check if wing exists
    Database db = await _databaseHelper.database;
    List<Map<String, dynamic>> maps = await db.query(
      'wings',
      where: 'manufacturer = ? AND name = ? AND size = ?',
      whereArgs: [manufacturer, model, size ?? ''],
    );

    if (maps.isNotEmpty) {
      return Wing.fromMap(maps.first);
    }

    // Create new wing
    final newWing = Wing(
      manufacturer: manufacturer,
      name: model,
      size: size ?? '',
      color: color ?? '',
      active: active,
    );

    final id = await insertWing(newWing);
    return newWing.copyWith(id: id);
  }

  // ========================================================================
  // FAVORITES OPERATIONS
  // ========================================================================

  /// Toggle favorite status for a local site
  Future<void> toggleSiteFavorite(int siteId) async {
    try {
      final db = await _databaseHelper.database;
      await db.execute(
        'UPDATE sites SET is_favorite = CASE WHEN is_favorite = 1 THEN 0 ELSE 1 END WHERE id = ?',
        [siteId]
      );
      LoggingService.action('Favorites', 'toggle_local_site', {'site_id': siteId});
    } catch (error, stackTrace) {
      LoggingService.error('DatabaseService: Failed to toggle favorite', error, stackTrace);
      rethrow;
    }
  }

  /// Check if a local site is favorited
  Future<bool> isSiteFavorite(int siteId) async {
    try {
      final db = await _databaseHelper.database;
      final result = await db.query(
        'sites',
        columns: ['is_favorite'],
        where: 'id = ?',
        whereArgs: [siteId]
      );
      return result.isNotEmpty && result.first['is_favorite'] == 1;
    } catch (error, stackTrace) {
      LoggingService.error('DatabaseService: Failed to check favorite status', error, stackTrace);
      return false;
    }
  }

  /// Get all favorite local sites as ParaglidingSite objects
  /// Only returns custom local sites (catalog_ref IS NULL)
  /// Sites linked to PGE sites should use PGE favorites table instead
  Future<List<ParaglidingSite>> getFavoriteSites() async {
    try {
      final db = await _databaseHelper.database;
      final results = await db.rawQuery('''
        SELECT
          s.*,
          COUNT(f.id) as flight_count,
          pge.wind_n, pge.wind_ne, pge.wind_e, pge.wind_se,
          pge.wind_s, pge.wind_sw, pge.wind_w, pge.wind_nw, pge.site_type,
          pge.altitude as pge_altitude,
          pge.country as pge_country
        FROM sites s
        LEFT JOIN pge_sites pge ON s.catalog_ref = pge.ref
        LEFT JOIN flights f ON f.launch_site_id = s.id
        WHERE s.is_favorite = 1 AND s.catalog_ref IS NULL
        GROUP BY s.id
      ''');

      final sites = <ParaglidingSite>[];
      for (final row in results) {
        final windDirections = ParaglidingSite.windDirectionsFrom(row);

        sites.add(ParaglidingSite(
          id: row['id'] as int?,
          name: row['name'] as String,
          latitude: (row['latitude'] as num).toDouble(),
          longitude: (row['longitude'] as num).toDouble(),
          altitude: (row['altitude'] as num?)?.toInt() ?? (row['pge_altitude'] as num?)?.toInt(),
          country: (row['country'] ?? row['pge_country']) as String?,
          siteType: (row['site_type'] as String?) ?? 'launch',
          windDirections: windDirections,
          description: null,
          rating: null,
          region: null,
          flightCount: row['flight_count'] as int? ?? 0,
          isFromLocalDb: true,
          catalogRef: row['catalog_ref'] as String?,  // Foreign key to PGE sites
        ));
      }

      LoggingService.structured('LOCAL_SITES_FAVORITES_QUERY', {
        'favorites_count': sites.length,
      });

      return sites;
    } catch (error, stackTrace) {
      LoggingService.error('DatabaseService: Failed to get favorite sites', error, stackTrace);
      return [];
    }
  }

  // ========================================================================
  // TRACKED PILOT OPERATIONS
  // ========================================================================

  /// All saved live pilots with their source ids and last known positions.
  Future<List<TrackedPilot>> getTrackedPilots() async {
    try {
      final db = await _databaseHelper.database;
      final pilotRows = await db.query(
        'tracked_pilots',
        orderBy: 'display_name COLLATE NOCASE',
      );
      final identifierRows = await db.query(
        'tracked_pilot_identifiers',
        orderBy: 'id',
      );
      final positionRows = await db.query('live_pilot_positions');

      final identifiersByPilot = <int, List<PilotIdentifier>>{};
      for (final row in identifierRows) {
        final source = PilotSource.fromDbValue(row['source'] as String?);
        if (source == null) continue;
        final pilotId = row['pilot_id'] as int;
        identifiersByPilot.putIfAbsent(pilotId, () => []).add(
              PilotIdentifier(
                source: source,
                externalId: row['external_id'] as String,
              ),
            );
      }

      final positionsByPilot = <int, LivePilotPosition>{};
      for (final row in positionRows) {
        final position = _livePilotPositionFromRow(row);
        if (position != null) positionsByPilot[position.pilotId] = position;
      }

      return pilotRows.map((row) {
        final id = row['id'] as int;
        return TrackedPilot(
          id: id,
          displayName: row['display_name'] as String,
          identifiers: identifiersByPilot[id] ?? const [],
          lastPosition: positionsByPilot[id],
        );
      }).toList();
    } catch (error, stackTrace) {
      LoggingService.error(
          'DatabaseService: Failed to get tracked pilots', error, stackTrace);
      rethrow;
    }
  }

  /// Save one pilot and its first source id.
  ///
  /// Throws [DuplicateTrackedPilotException] when the source id is already
  /// attached to a saved pilot.
  Future<int> addTrackedPilot({
    required String displayName,
    required PilotSource source,
    required String externalId,
  }) async {
    final db = await _databaseHelper.database;
    try {
      return await db.transaction((txn) async {
        final existing = await txn.query(
          'tracked_pilot_identifiers',
          columns: ['pilot_id'],
          where: 'source = ? AND external_id = ?',
          whereArgs: [source.dbValue, externalId],
          limit: 1,
        );
        if (existing.isNotEmpty) {
          throw const DuplicateTrackedPilotException(
              'That pilot is already in the filter.');
        }

        final now = DateTime.now().toUtc().toIso8601String();
        final pilotId = await txn.insert('tracked_pilots', {
          'display_name': displayName,
          'created_at': now,
          'updated_at': now,
        });
        await txn.insert('tracked_pilot_identifiers', {
          'pilot_id': pilotId,
          'source': source.dbValue,
          'external_id': externalId,
          'created_at': now,
        });
        return pilotId;
      });
    } on DuplicateTrackedPilotException {
      rethrow;
    } catch (error, stackTrace) {
      LoggingService.error(
          'DatabaseService: Failed to add tracked pilot', error, stackTrace);
      rethrow;
    }
  }

  /// Remove every filter entry, its source ids, and its saved positions.
  Future<void> clearTrackedPilots() async {
    final db = await _databaseHelper.database;
    try {
      await db.transaction((txn) async {
        await txn.delete('live_pilot_positions');
        await txn.delete('tracked_pilot_identifiers');
        await txn.delete('tracked_pilots');
      });
    } catch (error, stackTrace) {
      LoggingService.error(
          'DatabaseService: Failed to clear tracked pilots', error, stackTrace);
      rethrow;
    }
  }

  /// Remove a saved pilot, its source ids, and its last position.
  Future<void> removeTrackedPilot(int pilotId) async {
    final db = await _databaseHelper.database;
    try {
      await db.transaction((txn) async {
        await txn.delete(
          'live_pilot_positions',
          where: 'pilot_id = ?',
          whereArgs: [pilotId],
        );
        await txn.delete(
          'tracked_pilot_identifiers',
          where: 'pilot_id = ?',
          whereArgs: [pilotId],
        );
        await txn.delete(
          'tracked_pilots',
          where: 'id = ?',
          whereArgs: [pilotId],
        );
      });
    } catch (error, stackTrace) {
      LoggingService.error(
          'DatabaseService: Failed to remove tracked pilot', error, stackTrace);
      rethrow;
    }
  }

  /// Store the latest position that the app resolved for a saved pilot.
  Future<void> saveLivePilotPosition(LivePilotPosition position) async {
    try {
      final db = await _databaseHelper.database;
      await db.insert(
        'live_pilot_positions',
        _livePilotPositionToRow(position),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    } catch (error, stackTrace) {
      LoggingService.error(
          'DatabaseService: Failed to save live pilot position', error, stackTrace);
      rethrow;
    }
  }

  Map<String, Object?> _livePilotPositionToRow(LivePilotPosition position) {
    return {
      'pilot_id': position.pilotId,
      'source': position.source.dbValue,
      'source_id': position.sourceId,
      'latitude': position.latitude,
      'longitude': position.longitude,
      'altitude_m': position.altitudeMeters,
      'groundspeed_kmh': position.groundspeedKmh,
      'heading_deg': position.headingDegrees,
      'reported_at': position.reportedAt.toUtc().toIso8601String(),
      'saved_at': position.savedAt.toUtc().toIso8601String(),
      'tracking_delay_minutes': position.trackingDelayMinutes,
    };
  }

  LivePilotPosition? _livePilotPositionFromRow(Map<String, Object?> row) {
    final source = PilotSource.fromDbValue(row['source'] as String?);
    final reportedAt = DateTime.tryParse(row['reported_at'] as String? ?? '');
    final savedAt = DateTime.tryParse(row['saved_at'] as String? ?? '');
    if (source == null || reportedAt == null || savedAt == null) return null;
    return LivePilotPosition(
      pilotId: row['pilot_id'] as int,
      source: source,
      sourceId: row['source_id'] as String,
      latitude: (row['latitude'] as num).toDouble(),
      longitude: (row['longitude'] as num).toDouble(),
      altitudeMeters: (row['altitude_m'] as num?)?.toDouble(),
      groundspeedKmh: (row['groundspeed_kmh'] as num?)?.toDouble(),
      headingDegrees: (row['heading_deg'] as num?)?.toDouble(),
      reportedAt: reportedAt,
      savedAt: savedAt,
      trackingDelayMinutes: (row['tracking_delay_minutes'] as int?) ?? 0,
    );
  }
}
