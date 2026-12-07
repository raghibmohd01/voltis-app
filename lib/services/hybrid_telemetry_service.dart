import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_database/firebase_database.dart';
import '../models/telemetry.dart';
import '../config.dart';

enum DataSource { local, firebase, none }

class HybridTelemetryService {
  static final HybridTelemetryService instance = HybridTelemetryService._internal();

  final FirebaseAuth _auth = FirebaseAuth.instance;
  final FirebaseDatabase _database = FirebaseDatabase.instance;
  final String _endpoint;

  HybridTelemetryService._internal({String? endpoint}) : _endpoint = endpoint ?? telemetryEndpoint;

  final StreamController<Telemetry> _telemetryController = StreamController<Telemetry>.broadcast();
  final StreamController<DataSource> _dataSourceController = StreamController<DataSource>.broadcast();

  Timer? _pollingTimer;
  StreamSubscription? _firebaseSubscription;
  bool _isUsingFirebase = false;
  bool _isPollingLocal = false;
  Telemetry? _lastFirebaseTelemetry;
  DateTime? _lastFirebaseUpdateReceivedAt;

  Stream<Telemetry> get telemetryStream => _telemetryController.stream;
  Stream<DataSource> get dataSourceStream => _dataSourceController.stream;
  bool get isUsingFirebase => _isUsingFirebase;

  Future<User?> signInWithEmail(String email, String password) async {
    try {
      final userCredential = await _auth.signInWithEmailAndPassword(
        email: email, 
        password: password
      );
      return userCredential.user;
    } catch (e) {
      print("Failed to sign in with email: $e");
      return null;
    }
  }

  void start() {
    stop();
    _localFailureCount = 0;
    _isUsingFirebase = false;
    _dataSourceController.add(DataSource.none);
    _startPolling();
  }

  void stop() {
    _pollingTimer?.cancel();
    _pollingTimer = null;
    _firebaseSubscription?.cancel();
    _firebaseSubscription = null;
  }

  Future<void> refreshNow() async {
    final localOk = await _fetchLocal();
    if (localOk) {
      _localFailureCount = 0;
      if (_isUsingFirebase) {
        _switchToLocal();
      }
      return;
    }

    if (!_isUsingFirebase) {
      _localFailureCount = _maxLocalFailures;
      _switchToFirebase();
    }

    try {
      final snapshot = await _database.ref('/telemetry/live').get();
      if (snapshot.exists && snapshot.value != null) {
        final raw = Map<String, dynamic>.from(snapshot.value as Map<dynamic, dynamic>);
        _emitFirebaseTelemetry(raw);
      }
    } catch (_) {}
  }

  void _emitFirebaseTelemetry(Map<String, dynamic> raw) {
    final parsed = Telemetry.fromJson(raw);
    _lastFirebaseTelemetry = parsed;
    _lastFirebaseUpdateReceivedAt = DateTime.now();
    _telemetryController.add(parsed);
  }

  int _localFailureCount = 0;
  static const int _maxLocalFailures = 3;

  void _startPolling() {
    _pollingTimer = Timer.periodic(const Duration(seconds: 3), (timer) async {
      if (_isPollingLocal) return;
      _isPollingLocal = true;
      try {
        bool localSuccess = await _fetchLocal();
        if (!localSuccess) {
          _localFailureCount++;
          if (_localFailureCount >= _maxLocalFailures && !_isUsingFirebase) {
            _switchToFirebase();
          } else if (_isUsingFirebase && _lastFirebaseTelemetry != null) {
            // Re-evaluate cloud staleness if ESP32 stopped pushing
            final lastRx = _lastFirebaseUpdateReceivedAt;
            if (lastRx != null &&
                DateTime.now().difference(lastRx) > const Duration(seconds: 45) &&
                _lastFirebaseTelemetry!.status != 'offline') {
              final t = _lastFirebaseTelemetry!;
              final stale = Telemetry(
                status: 'offline',
                inverterConnected: false,
                batteryVoltage: t.batteryVoltage,
                batteryCurrent: t.batteryCurrent,
                pvVoltage: t.pvVoltage,
                pvCurrent: t.pvCurrent,
                pvPower: t.pvPower,
                acInputVoltage: t.acInputVoltage,
                acInputFrequency: t.acInputFrequency,
                acOutputVoltage: t.acOutputVoltage,
                acOutputFrequency: t.acOutputFrequency,
                loadPercentage: t.loadPercentage,
                pvEnergy: t.pvEnergy,
                lastUpdateMs: t.lastUpdateMs,
                lastUpdatedSec: t.lastUpdatedSec,
              );
              _lastFirebaseTelemetry = stale;
              _telemetryController.add(stale);
            }
          }
        } else {
          _localFailureCount = 0;
          if (_isUsingFirebase) {
            _switchToLocal();
          }
        }
      } finally {
        _isPollingLocal = false;
      }
    });
    // Trigger immediately
    _fetchLocal().then((success) {
      if (!success) {
        _localFailureCount = _maxLocalFailures;
        if (!_isUsingFirebase) {
          _switchToFirebase();
        }
      } else {
        _localFailureCount = 0;
      }
    });
  }

  Future<bool> _fetchLocal() async {
    try {
      final response = await http.get(Uri.parse(_endpoint)).timeout(const Duration(seconds: 2));
      if (response.statusCode == 200) {
        final json = jsonDecode(response.body);
        final data = Telemetry.fromJson(json);
        _telemetryController.add(data);
        _dataSourceController.add(DataSource.local);
        return true;
      }
    } catch (_) {
      // Ignored, will return false below
    }
    return false;
  }

  void _switchToFirebase() {
    _isUsingFirebase = true;
    _dataSourceController.add(DataSource.firebase);
    _firebaseSubscription?.cancel();
    _firebaseSubscription = _database.ref('/telemetry/live').onValue.listen((event) {
      if (_isUsingFirebase && event.snapshot.value != null) {
        final data = event.snapshot.value as Map<dynamic, dynamic>;
        _emitFirebaseTelemetry(Map<String, dynamic>.from(data));
      }
    });
  }

  void _switchToLocal() {
    _isUsingFirebase = false;
    _firebaseSubscription?.cancel();
    _dataSourceController.add(DataSource.local);
  }

  Future<List<Map<String, dynamic>>> getFirebaseHistoryForDay(int day, {DateTime? targetDate}) async {
    try {
      final snapshot = await _database.ref('/telemetry/history/day_$day').get();
      
      if (snapshot.exists && snapshot.value != null) {
        final data = snapshot.value as Map<dynamic, dynamic>;
        
        final List<Map<String, dynamic>> history = [];

        DateTime effectiveDate;
        if (targetDate != null) {
          effectiveDate = targetDate;
        } else {
          final now = DateTime.now();
          int targetMonth = now.month;
          int targetYear = now.year;
          if (day > now.day) {
            targetMonth--;
            if (targetMonth < 1) {
              targetMonth = 12;
              targetYear--;
            }
          }
          effectiveDate = DateTime(targetYear, targetMonth, day);
        }

        final startMs = DateTime(effectiveDate.year, effectiveDate.month, effectiveDate.day, 0, 0, 0).millisecondsSinceEpoch;
        final endMs = DateTime(effectiveDate.year, effectiveDate.month, effectiveDate.day, 23, 59, 59, 999).millisecondsSinceEpoch;

        data.forEach((key, value) {
          if (value == null) return;
          final entry = Map<String, dynamic>.from(value as Map<dynamic, dynamic>);
          // Check if timestamp exists
          if (entry['timestamp'] != null) {
            // ESP32 sends timestamp in seconds, convert to milliseconds
            final int tsInSeconds = (entry['timestamp'] as num).toInt();
            final int tsMs = tsInSeconds * 1000;
            
            // Only keep entries belonging to this exact calendar day!
            if (tsMs >= startMs && tsMs <= endMs) {
              entry['timestamp'] = tsMs;
              history.add(entry);
            }
          }
        });
        
        // Sort by timestamp
        history.sort((a, b) => (a['timestamp'] as int).compareTo(b['timestamp'] as int));
        return history;
      }
    } catch (e) {
      print("Failed to fetch Firebase history: $e");
    }
    return [];
  }

  Future<Map<int, List<Map<String, dynamic>>>> getAllFirebaseHistory() async {
    try {
      final snapshot = await _database.ref('/telemetry/history').get();
      final Map<int, List<Map<String, dynamic>>> allData = {};
      
      if (snapshot.exists && snapshot.value != null) {
        final data = snapshot.value as Map<dynamic, dynamic>;
        
        data.forEach((dayKey, dayData) {
          if (dayData == null) return;
          final dayString = dayKey.toString().replaceAll('day_', '');
          final dayInt = int.tryParse(dayString);
          if (dayInt == null) return;
          
          final List<Map<String, dynamic>> history = [];
          final slots = dayData as Map<dynamic, dynamic>;
          
          slots.forEach((slotKey, value) {
            if (value == null) return;
            final entry = Map<String, dynamic>.from(value as Map<dynamic, dynamic>);
            if (entry['timestamp'] != null) {
              final int tsInSeconds = (entry['timestamp'] as num).toInt();
              entry['timestamp'] = tsInSeconds * 1000;
              history.add(entry);
            }
          });
          
          history.sort((a, b) => (a['timestamp'] as int).compareTo(b['timestamp'] as int));
          allData[dayInt] = history;
        });
        
        return allData;
      }
    } catch (e) {
      print("Failed to fetch all Firebase history: $e");
    }
    return {};
  }

  /// Fetches active water-heating sessions from the last 48 hours and prunes older records.
  Future<List<Map<String, dynamic>>> getGeyserHeatingHistory48h() async {
    try {
      final snapshot = await _database.ref('/telemetry/controls/geyser_history').get();
      if (!snapshot.exists || snapshot.value == null) return [];

      final raw = snapshot.value as Map<dynamic, dynamic>;
      final int nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final int cutoffSec = nowSec - (48 * 3600);
      final List<Map<String, dynamic>> sessions = [];

      raw.forEach((key, value) {
        if (value == null || value is! Map) return;
        final entry = Map<String, dynamic>.from(value);
        final int startSec = (entry['start'] as num?)?.toInt() ?? 0;
        final int endSec = (entry['end'] as num?)?.toInt() ?? startSec;

        if (endSec > 0 && endSec < cutoffSec) {
          // Prune records older than 48 hours
          _database.ref('/telemetry/controls/geyser_history/$key').remove().catchError((_) {});
          return;
        }

        if (startSec >= cutoffSec) {
          sessions.add({
            'id': key.toString(),
            'start': startSec * 1000,
            'end': endSec * 1000,
            'duration_sec': (entry['duration_sec'] as num?)?.toInt() ?? (endSec - startSec).clamp(0, 86400),
            'status': entry['status']?.toString() ?? 'completed',
            'end_reason': entry['end_reason']?.toString() ?? '',
            'start_pv_w': (entry['start_pv_w'] as num?)?.toDouble() ?? 0.0,
            'end_pv_w': (entry['end_pv_w'] as num?)?.toDouble() ?? 0.0,
            'min_batt_v': (entry['min_batt_v'] as num?)?.toDouble() ?? 0.0,
            'end_batt_v': (entry['end_batt_v'] as num?)?.toDouble() ?? 0.0,
          });
        }
      });

      sessions.sort((a, b) => (b['start'] as int).compareTo(a['start'] as int));
      return sessions;
    } catch (e) {
      print("Failed to fetch geyser heating history: $e");
      return [];
    }
  }
}
