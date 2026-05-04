import 'dart:async';
import 'dart:convert';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

const Color kPrimaryBlue = Color(0xFF2F80ED);
const Color kTealGreen = Color(0xFF27C1A9);
const Color kLightTeal = Color(0xFF2DD4BF);
const Color kDarkBlueText = Color(0xFF1E3A8A);
const String kThermoDeviceAsset = 'assets/images/thermo_device.png';
const String kThermoAppIconAsset = 'assets/images/thermo_app_icon.png';
const String kThermoIntroGifAsset = 'assets/images/thermo_intro.gif';

void main() {
  runApp(const ThermoSenseHubApp());
}

class ThermoSenseHubApp extends StatelessWidget {
  const ThermoSenseHubApp({super.key});

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme =
        ColorScheme.fromSeed(
          seedColor: kPrimaryBlue,
          brightness: Brightness.light,
        ).copyWith(
          primary: kPrimaryBlue,
          secondary: kTealGreen,
          tertiary: kLightTeal,
          surface: Colors.white,
          onSurface: kDarkBlueText,
        );

    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'ThermoSenseHub',
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: scheme,
        scaffoldBackgroundColor: Colors.white,
        textTheme: ThemeData.light().textTheme.apply(
          bodyColor: kDarkBlueText,
          displayColor: kDarkBlueText,
        ),
        cardTheme: CardThemeData(
          color: Colors.white,
          elevation: 0,
          margin: EdgeInsets.zero,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(28),
            side: BorderSide(color: kPrimaryBlue.withValues(alpha: 0.08)),
          ),
        ),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: Colors.white,
          hintStyle: TextStyle(color: kDarkBlueText.withValues(alpha: 0.45)),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(18),
            borderSide: BorderSide(color: kPrimaryBlue.withValues(alpha: 0.15)),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(18),
            borderSide: BorderSide(color: kPrimaryBlue.withValues(alpha: 0.15)),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(18),
            borderSide: const BorderSide(color: kPrimaryBlue, width: 1.4),
          ),
        ),
      ),
      home: const ThermoSenseHubIntroGate(),
    );
  }
}

class ThermoSenseHubIntroGate extends StatefulWidget {
  const ThermoSenseHubIntroGate({super.key});

  @override
  State<ThermoSenseHubIntroGate> createState() =>
      _ThermoSenseHubIntroGateState();
}

class _ThermoSenseHubIntroGateState extends State<ThermoSenseHubIntroGate> {
  Timer? _introTimer;
  bool _showDashboard = false;

  @override
  void initState() {
    super.initState();
    _introTimer = Timer(const Duration(milliseconds: 8900), () {
      if (mounted) {
        setState(() {
          _showDashboard = true;
        });
      }
    });
  }

  @override
  void dispose() {
    _introTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return _showDashboard
        ? const ThermoDashboardPage()
        : const ThermoIntroScreen();
  }
}

class ThermoIntroScreen extends StatelessWidget {
  const ThermoIntroScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      body: SizedBox.expand(
        child: Image.asset(
          kThermoIntroGifAsset,
          fit: BoxFit.cover,
          alignment: Alignment.center,
        ),
      ),
    );
  }
}

class ThermoDashboardPage extends StatefulWidget {
  const ThermoDashboardPage({super.key});

  @override
  State<ThermoDashboardPage> createState() => _ThermoDashboardPageState();
}

class _ThermoDashboardPageState extends State<ThermoDashboardPage> {
  static const String _defaultBaseUrl = 'http://192.168.4.1';
  static const String _historyKey = 'temperature_history';
  static const String _baseUrlKey = 'device_base_url';

  final TextEditingController _endpointController = TextEditingController(
    text: _defaultBaseUrl,
  );

  SharedPreferences? _prefs;
  Timer? _pollTimer;
  DeviceStatus? _status;
  List<TemperatureReading> _history = <TemperatureReading>[];
  bool _isFetching = false;
  bool _autoRefresh = true;
  String? _errorMessage;
  DateTime? _lastUpdatedAt;

  @override
  void initState() {
    super.initState();
    _bootstrap();
  }

  Future<void> _bootstrap() async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    final String? savedBaseUrl = prefs.getString(_baseUrlKey);
    final List<String> savedHistory =
        prefs.getStringList(_historyKey) ?? <String>[];

    final List<TemperatureReading> history =
        savedHistory
            .map(TemperatureReading.fromStorage)
            .whereType<TemperatureReading>()
            .toList()
          ..sort(
            (TemperatureReading a, TemperatureReading b) =>
                b.timestamp.compareTo(a.timestamp),
          );

    setState(() {
      _prefs = prefs;
      if (savedBaseUrl != null && savedBaseUrl.isNotEmpty) {
        _endpointController.text = savedBaseUrl;
      }
      _history = history;
    });

    _startPolling();
    await _fetchStatus(showLoader: true);
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _endpointController.dispose();
    super.dispose();
  }

  void _startPolling() {
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (_autoRefresh) {
        _fetchStatus();
      }
    });
  }

  Uri _buildStatusUri() {
    final String normalized = _endpointController.text.trim().replaceAll(
      RegExp(r'/$'),
      '',
    );
    return Uri.parse('$normalized/api/status');
  }

  Future<void> _fetchStatus({bool showLoader = false}) async {
    final String baseUrl = _endpointController.text.trim();
    if (baseUrl.isEmpty) {
      setState(() {
        _errorMessage = 'Enter the ThermoSenseHub device URL first.';
      });
      return;
    }

    if (showLoader) {
      setState(() {
        _isFetching = true;
      });
    }

    try {
      await _prefs?.setString(_baseUrlKey, baseUrl);
      final http.Response response = await http
          .get(_buildStatusUri())
          .timeout(const Duration(seconds: 5));

      if (response.statusCode != 200) {
        throw Exception('Device returned ${response.statusCode}.');
      }

      final Map<String, dynamic> payload =
          jsonDecode(response.body) as Map<String, dynamic>;
      final DeviceStatus status = DeviceStatus.fromJson(payload);
      await _storeReadingIfNeeded(status);

      if (!mounted) {
        return;
      }

      setState(() {
        _status = status;
        _errorMessage = null;
        _lastUpdatedAt = DateTime.now();
      });
    } catch (_) {
      if (!mounted) {
        return;
      }

      setState(() {
        _errorMessage =
            'Could not reach the device. Connect to the same Wi-Fi or BabyHub_Local hotspot and try again.';
      });
    } finally {
      if (mounted && showLoader) {
        setState(() {
          _isFetching = false;
        });
      }
    }
  }

  Future<void> _storeReadingIfNeeded(DeviceStatus status) async {
    if (!status.hasValidReading) {
      return;
    }

    final DateTime now = DateTime.now();
    final TemperatureReading nextReading = TemperatureReading(
      timestamp: now,
      celsius: status.temperatureC,
      fahrenheit: status.temperatureF,
      state: status.label,
    );

    final TemperatureReading? latest = _history.isEmpty ? null : _history.first;
    final bool shouldStore =
        latest == null ||
        (latest.celsius - nextReading.celsius).abs() >= 0.1 ||
        now.difference(latest.timestamp) >= const Duration(minutes: 1);

    if (!shouldStore) {
      return;
    }

    final List<TemperatureReading> updated = <TemperatureReading>[
      nextReading,
      ..._history,
    ];
    if (updated.length > 120) {
      updated.removeRange(120, updated.length);
    }

    await _prefs?.setStringList(
      _historyKey,
      updated.map((TemperatureReading item) => item.toStorage()).toList(),
    );

    if (!mounted) {
      _history = updated;
      return;
    }

    setState(() {
      _history = updated;
    });
  }

  Future<void> _clearHistory() async {
    await _prefs?.remove(_historyKey);
    if (!mounted) {
      return;
    }
    setState(() {
      _history = <TemperatureReading>[];
    });
  }

  String _formatTimestamp(DateTime value) {
    final int hourValue = value.hour % 12 == 0 ? 12 : value.hour % 12;
    final String minute = value.minute.toString().padLeft(2, '0');
    final String period = value.hour >= 12 ? 'PM' : 'AM';
    return '${value.day}/${value.month}/${value.year}  $hourValue:$minute $period';
  }

  @override
  Widget build(BuildContext context) {
    final TemperatureStats stats = TemperatureStats.fromReadings(_history);

    return Scaffold(
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: <Color>[
              kPrimaryBlue.withValues(alpha: 0.12),
              kLightTeal.withValues(alpha: 0.16),
              Colors.white,
            ],
          ),
        ),
        child: SafeArea(
          child: RefreshIndicator(
            color: kPrimaryBlue,
            onRefresh: () => _fetchStatus(showLoader: true),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 28),
              children: <Widget>[
                HeroHeader(
                  status: _status,
                  lastUpdatedAt: _lastUpdatedAt,
                  formatter: _formatTimestamp,
                ),
                const SizedBox(height: 18),
                SectionCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        'Connect to Device',
                        style: Theme.of(context).textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w800,
                          color: kDarkBlueText,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Use the same Wi-Fi as the hardware, or connect to the BabyHub_Local hotspot.',
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: kDarkBlueText.withValues(alpha: 0.7),
                        ),
                      ),
                      const SizedBox(height: 16),
                      TextField(
                        controller: _endpointController,
                        keyboardType: TextInputType.url,
                        decoration: const InputDecoration(
                          labelText: 'Device URL',
                          hintText: 'http://192.168.4.1',
                          prefixIcon: Icon(Icons.wifi_tethering_rounded),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 10,
                        runSpacing: 10,
                        children: <Widget>[
                          FilledButton.icon(
                            onPressed: _isFetching
                                ? null
                                : () => _fetchStatus(showLoader: true),
                            style: FilledButton.styleFrom(
                              backgroundColor: kPrimaryBlue,
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 18,
                                vertical: 14,
                              ),
                            ),
                            icon: _isFetching
                                ? const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Colors.white,
                                    ),
                                  )
                                : const Icon(Icons.sync_rounded),
                            label: Text(
                              _isFetching ? 'Fetching...' : 'Fetch Temperature',
                            ),
                          ),
                          OutlinedButton.icon(
                            onPressed: () {
                              setState(() {
                                _endpointController.text = _defaultBaseUrl;
                              });
                            },
                            icon: const Icon(Icons.router_rounded),
                            label: const Text('Use Hotspot IP'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      SwitchListTile(
                        value: _autoRefresh,
                        onChanged: (bool value) {
                          setState(() {
                            _autoRefresh = value;
                          });
                        },
                        activeThumbColor: kTealGreen,
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Auto refresh every 5 seconds'),
                        subtitle: const Text(
                          'Keeps the baby monitor dashboard live.',
                        ),
                      ),
                      if (_errorMessage != null) ...<Widget>[
                        const SizedBox(height: 8),
                        Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: Colors.red.shade50,
                            borderRadius: BorderRadius.circular(18),
                          ),
                          child: Text(
                            _errorMessage!,
                            style: TextStyle(
                              color: Colors.red.shade700,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 18),
                AnimatedPopCard(
                  child: SectionCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          'Live Status',
                          style: Theme.of(context).textTheme.titleLarge
                              ?.copyWith(
                                fontWeight: FontWeight.w800,
                                color: kDarkBlueText,
                              ),
                        ),
                        const SizedBox(height: 16),
                        Row(
                          children: <Widget>[
                            Expanded(
                              child: MetricTile(
                                label: 'Celsius',
                                value: _status?.hasValidReading == true
                                    ? '${_status!.temperatureC.toStringAsFixed(1)} deg C'
                                    : '--.- deg C',
                                icon: Icons.device_thermostat_rounded,
                                accent: kPrimaryBlue,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: MetricTile(
                                label: 'Fahrenheit',
                                value: _status?.hasValidReading == true
                                    ? '${_status!.temperatureF.toStringAsFixed(1)} deg F'
                                    : '--.- deg F',
                                icon: Icons.thermostat_auto_rounded,
                                accent: kLightTeal,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: <Widget>[
                            Expanded(
                              child: StatusPill(
                                label: 'State',
                                value: _status?.label ?? 'NO READ',
                                color: _status?.statusColor ?? kPrimaryBlue,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: StatusPill(
                                label: 'Battery',
                                value: _status == null
                                    ? '--'
                                    : '${_status!.batteryPercent}%',
                                color: kTealGreen,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 10,
                          runSpacing: 10,
                          children: <Widget>[
                            InfoChip(
                              icon: Icons.wifi_rounded,
                              text: _status == null
                                  ? 'Waiting for device'
                                  : (_status!.wifiConnected
                                        ? 'Connected on same Wi-Fi'
                                        : 'Hotspot quick-check mode'),
                            ),
                            InfoChip(
                              icon: Icons.memory_rounded,
                              text: _status == null
                                  ? 'Mode: --'
                                  : 'Mode: ${_status!.modeLabel}',
                            ),
                            InfoChip(
                              icon: Icons.link_rounded,
                              text: _status == null
                                  ? 'IP unavailable'
                                  : 'STA ${_status!.staIp} | AP ${_status!.apIp}',
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                AnimatedPopCard(
                  reverseMotion: true,
                  child: SectionCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: <Widget>[
                            Text(
                              'Reading Stats',
                              style: Theme.of(context).textTheme.titleLarge
                                  ?.copyWith(
                                    fontWeight: FontWeight.w800,
                                    color: kDarkBlueText,
                                  ),
                            ),
                            Text(
                              _history.isNotEmpty
                                  ? '${_history.length} saved'
                                  : '0 saved',
                              style: Theme.of(context).textTheme.bodyMedium
                                  ?.copyWith(
                                    color: kDarkBlueText.withValues(alpha: 0.7),
                                    fontWeight: FontWeight.w700,
                                  ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),
                        Row(
                          children: <Widget>[
                            Expanded(
                              child: MetricTile(
                                label: 'Average',
                                value: stats.averageLabel,
                                icon: Icons.show_chart_rounded,
                                accent: kPrimaryBlue,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: MetricTile(
                                label: 'Highest',
                                value: stats.maxLabel,
                                icon: Icons.north_rounded,
                                accent: Colors.redAccent,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: <Widget>[
                            Expanded(
                              child: MetricTile(
                                label: 'Lowest',
                                value: stats.minLabel,
                                icon: Icons.south_rounded,
                                accent: kTealGreen,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: MetricTile(
                                label: 'High Alerts',
                                value: '${stats.highCount}',
                                icon: Icons.warning_amber_rounded,
                                accent: Colors.orangeAccent.shade700,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        Wrap(
                          spacing: 10,
                          runSpacing: 10,
                          children: <Widget>[
                            InfoChip(
                              icon: Icons.favorite_rounded,
                              text: 'Normal: ${stats.normalCount}',
                            ),
                            InfoChip(
                              icon: Icons.ac_unit_rounded,
                              text: 'Low: ${stats.lowCount}',
                            ),
                            InfoChip(
                              icon: Icons.local_fire_department_rounded,
                              text: 'High: ${stats.highCount}',
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                SectionCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: <Widget>[
                          Text(
                            'Temperature History',
                            style: Theme.of(context).textTheme.titleLarge
                                ?.copyWith(
                                  fontWeight: FontWeight.w800,
                                  color: kDarkBlueText,
                                ),
                          ),
                          TextButton.icon(
                            onPressed: _history.isEmpty ? null : _clearHistory,
                            icon: const Icon(Icons.delete_outline_rounded),
                            label: const Text('Clear'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      if (_history.isEmpty)
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(18),
                          decoration: BoxDecoration(
                            color: kLightTeal.withValues(alpha: 0.08),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: const Text(
                            'No readings saved yet. Fetch the device data to start building history and states.',
                          ),
                        )
                      else
                        ..._history
                            .take(10)
                            .map(
                              (TemperatureReading item) => Padding(
                                padding: const EdgeInsets.only(bottom: 10),
                                child: HistoryTile(
                                  reading: item,
                                  timestamp: _formatTimestamp(item.timestamp),
                                ),
                              ),
                            ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class AnimatedPopCard extends StatefulWidget {
  const AnimatedPopCard({
    super.key,
    required this.child,
    this.reverseMotion = false,
  });

  final Widget child;
  final bool reverseMotion;

  @override
  State<AnimatedPopCard> createState() => _AnimatedPopCardState();
}

class _AnimatedPopCardState extends State<AnimatedPopCard>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _scaleAnimation;
  late final Animation<double> _floatAnimation;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2600),
    )..repeat(reverse: true);

    _scaleAnimation = Tween<double>(
      begin: 0.992,
      end: 1.008,
    ).animate(CurvedAnimation(parent: _controller, curve: Curves.easeInOut));

    _floatAnimation = Tween<double>(
      begin: widget.reverseMotion ? -3 : 3,
      end: widget.reverseMotion ? 3 : -3,
    ).animate(CurvedAnimation(parent: _controller, curve: Curves.easeInOut));
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      child: widget.child,
      builder: (BuildContext context, Widget? child) {
        return Transform.translate(
          offset: Offset(0, _floatAnimation.value),
          child: Transform.scale(scale: _scaleAnimation.value, child: child),
        );
      },
    );
  }
}

class SectionCard extends StatelessWidget {
  const SectionCard({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(padding: const EdgeInsets.all(20), child: child),
    );
  }
}

class MetricTile extends StatelessWidget {
  const MetricTile({
    super.key,
    required this.label,
    required this.value,
    required this.icon,
    required this.accent,
  });

  final String label;
  final String value;
  final IconData icon;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(22),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(icon, color: accent),
          const SizedBox(height: 14),
          Text(
            label,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.w700,
              color: kDarkBlueText.withValues(alpha: 0.74),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            value,
            style: Theme.of(context).textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.w900,
              color: kDarkBlueText,
            ),
          ),
        ],
      ),
    );
  }
}

class StatusPill extends StatelessWidget {
  const StatusPill({
    super.key,
    required this.label,
    required this.value,
    required this.color,
  });

  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            label,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.w700,
              color: kDarkBlueText.withValues(alpha: 0.72),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            value,
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w900,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}

class InfoChip extends StatelessWidget {
  const InfoChip({super.key, required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: kPrimaryBlue.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(icon, size: 18, color: kDarkBlueText),
          const SizedBox(width: 8),
          Text(
            text,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: kDarkBlueText,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

class HistoryTile extends StatelessWidget {
  const HistoryTile({
    super.key,
    required this.reading,
    required this.timestamp,
  });

  final TemperatureReading reading;
  final String timestamp;

  @override
  Widget build(BuildContext context) {
    final TemperatureLogProfile profile = TemperatureLogProfile.fromReading(
      reading,
    );

    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: () => showDialog<void>(
          context: context,
          builder: (BuildContext context) => TemperatureLogDialog(
            reading: reading,
            timestamp: timestamp,
            profile: profile,
          ),
        ),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: profile.background,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Row(
            children: <Widget>[
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: profile.iconBubble,
                  shape: BoxShape.circle,
                ),
                child: Icon(Icons.monitor_heart_rounded, color: profile.accent),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      '${reading.celsius.toStringAsFixed(1)} deg C | ${reading.fahrenheit.toStringAsFixed(1)} deg F',
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w900,
                        color: kDarkBlueText,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      timestamp,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: kDarkBlueText.withValues(alpha: 0.64),
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Column(
                children: <Widget>[
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      profile.label,
                      style: TextStyle(
                        color: profile.accent,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Container(
                    decoration: const BoxDecoration(
                      color: Colors.white,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      Icons.volume_up_rounded,
                      size: 18,
                      color: profile.accent,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class TemperatureLogDialog extends StatelessWidget {
  const TemperatureLogDialog({
    super.key,
    required this.reading,
    required this.timestamp,
    required this.profile,
  });

  final TemperatureReading reading;
  final String timestamp;
  final TemperatureLogProfile profile;

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
      child: Container(
        constraints: const BoxConstraints(maxHeight: 560),
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(28),
          boxShadow: <BoxShadow>[
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.14),
              blurRadius: 28,
              offset: const Offset(0, 14),
            ),
          ],
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Align(
                alignment: Alignment.topRight,
                child: IconButton(
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close_rounded),
                ),
              ),
              Image.asset(profile.imageAsset, height: 220, fit: BoxFit.contain),
              const SizedBox(height: 12),
              Text(
                profile.title,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w900,
                  color: kDarkBlueText,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                '${reading.celsius.toStringAsFixed(1)} deg C | ${reading.fahrenheit.toStringAsFixed(1)} deg F',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: kDarkBlueText.withValues(alpha: 0.74),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                timestamp,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                  color: kDarkBlueText.withValues(alpha: 0.6),
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 18),
              LanguageAudioRow(
                label: 'English',
                instruction: profile.englishInstruction,
                assetPath: profile.englishAudio,
                accent: profile.accent,
              ),
              const SizedBox(height: 10),
              LanguageAudioRow(
                label: 'Marathi',
                instruction: profile.marathiInstruction,
                assetPath: profile.marathiAudio,
                accent: profile.accent,
              ),
              const SizedBox(height: 10),
              LanguageAudioRow(
                label: 'Hindi',
                instruction: profile.hindiInstruction,
                assetPath: profile.hindiAudio,
                accent: profile.accent,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class LanguageAudioRow extends StatelessWidget {
  LanguageAudioRow({
    super.key,
    required this.label,
    required this.instruction,
    required this.assetPath,
    required this.accent,
  });

  final String label;
  final String instruction;
  final String assetPath;
  final Color accent;

  static final AudioPlayer _player = AudioPlayer();

  Future<void> _playAudio(BuildContext context) async {
    try {
      await _player.stop();
      await _player.play(AssetSource(assetPath.replaceFirst('assets/', '')));
    } catch (_) {
      if (!context.mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Audio could not be played')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: kPrimaryBlue.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          IconButton.filledTonal(
            onPressed: () => _playAudio(context),
            style: IconButton.styleFrom(
              backgroundColor: accent.withValues(alpha: 0.14),
              visualDensity: VisualDensity.compact,
            ),
            icon: Icon(Icons.volume_up_rounded, color: accent),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  label,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                    color: kDarkBlueText,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  instruction,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: kDarkBlueText.withValues(alpha: 0.72),
                    height: 1.35,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class TemperatureLogProfile {
  const TemperatureLogProfile({
    required this.label,
    required this.title,
    required this.imageAsset,
    required this.englishAudio,
    required this.marathiAudio,
    required this.hindiAudio,
    required this.englishInstruction,
    required this.marathiInstruction,
    required this.hindiInstruction,
    required this.accent,
    required this.background,
    required this.iconBubble,
  });

  final String label;
  final String title;
  final String imageAsset;
  final String englishAudio;
  final String marathiAudio;
  final String hindiAudio;
  final String englishInstruction;
  final String marathiInstruction;
  final String hindiInstruction;
  final Color accent;
  final Color background;
  final Color iconBubble;

  static const TemperatureLogProfile low = TemperatureLogProfile(
    label: 'LOW',
    title: 'Low Temperature Alert',
    imageAsset: 'assets/ranges/images/low.png',
    englishAudio: 'assets/ranges/audio/low-eng.mp3',
    marathiAudio: 'assets/ranges/audio/low-marathi.mp3',
    hindiAudio: 'assets/ranges/audio/low-hindi.mp3',
    englishInstruction:
        'Keep the baby warm with light clothing or blanket.\nEnsure proper feeding and room temperature comfort.',
    marathiInstruction:
        'बाळाला हलके कपडे आणि ब्लँकेटने उबदार ठेवा.\nयोग्य आहार द्या आणि खोलीचे तापमान आरामदायक ठेवा.',
    hindiInstruction:
        'बच्चे को हल्के कपड़ों और कंबल से गर्म रखें।\nसही दूध या खुराक दें और कमरे का तापमान ठीक रखें।',
    accent: kTealGreen,
    background: Color(0xFFEAFBFD),
    iconBubble: Color(0xFFD3F6F0),
  );

  static const TemperatureLogProfile normal = TemperatureLogProfile(
    label: 'NORMAL',
    title: 'Normal Temperature',
    imageAsset: 'assets/ranges/images/normal.png',
    englishAudio: 'assets/ranges/audio/normal-eng.mp3',
    marathiAudio: 'assets/ranges/audio/normal-marathi.mp3',
    hindiAudio: 'assets/ranges/audio/normal-hindi.mp3',
    englishInstruction:
        'Maintain normal care and regular feeding.\nKeep the baby clean, comfortable, and hydrated.',
    marathiInstruction:
        'नेहमीप्रमाणे काळजी घ्या आणि नियमित आहार द्या.\nबाळाला स्वच्छ, आरामदायक आणि हायड्रेटेड ठेवा.',
    hindiInstruction:
        'सामान्य देखभाल और नियमित दूध या खुराक दें।\nबच्चे को साफ, आरामदायक और हाइड्रेटेड रखें।',
    accent: kPrimaryBlue,
    background: Color(0xFFE9F1FF),
    iconBubble: Color(0xFFD5E6FF),
  );

  static const TemperatureLogProfile high = TemperatureLogProfile(
    label: 'HIGH',
    title: 'High Temperature Alert',
    imageAsset: 'assets/ranges/images/high1.png',
    englishAudio: 'assets/ranges/audio/high-eng.mp3',
    marathiAudio: 'assets/ranges/audio/high-marathi.mp3',
    hindiAudio: 'assets/ranges/audio/high-hindi.mp3',
    englishInstruction:
        'Seek medical advice immediately and keep baby cool.\nUse a lukewarm sponge if needed and monitor closely.',
    marathiInstruction:
        'ताबडतोब डॉक्टरांचा सल्ला घ्या आणि बाळाला थंड ठेवा.\nगरज असल्यास कोमट पाण्याने पुसा आणि लक्ष ठेवा.',
    hindiInstruction:
        'तुरंत डॉक्टर से संपर्क करें और बच्चे को ठंडा रखें।\nज़रूरत हो तो गुनगुने पानी से पोंछें और ध्यान रखें।',
    accent: Color(0xFFFFB300),
    background: Color(0xFFFFF2E8),
    iconBubble: Color(0xFFFFE9BF),
  );

  static const TemperatureLogProfile veryHigh = TemperatureLogProfile(
    label: 'VERY HIGH',
    title: 'Very High Temperature Alert',
    imageAsset: 'assets/ranges/images/high2.png',
    englishAudio: 'assets/ranges/audio/vhigh-eng.mp3',
    marathiAudio: 'assets/ranges/audio/vhigh-marathi.mp3',
    hindiAudio: 'assets/ranges/audio/vhigh-hindi.mp3',
    englishInstruction:
        'Seek immediate medical attention and do not delay.\nKeep the baby cool and monitor continuously until help arrives.',
    marathiInstruction:
        'ताबडतोब डॉक्टरांकडे जा, विलंब करू नका.\nबाळाला थंड ठेवा आणि सतत लक्ष ठेवा.',
    hindiInstruction:
        'तुरंत डॉक्टर के पास जाएं, देरी न करें।\nबच्चे को ठंडा रखें और लगातार निगरानी करें।',
    accent: Color(0xFFFF7A59),
    background: Color(0xFFFFF2F1),
    iconBubble: Color(0xFFFFE3DE),
  );

  static TemperatureLogProfile fromReading(TemperatureReading reading) {
    switch (reading.state) {
      case 'LOW':
        return low;
      case 'VERY HIGH':
        return veryHigh;
      case 'HIGH':
        return high;
      case 'NORMAL':
      default:
        return normal;
    }
  }
}

class HeroHeader extends StatelessWidget {
  const HeroHeader({
    super.key,
    required this.status,
    required this.lastUpdatedAt,
    required this.formatter,
  });

  final DeviceStatus? status;
  final DateTime? lastUpdatedAt;
  final String Function(DateTime) formatter;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(32),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[kPrimaryBlue, kTealGreen],
        ),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: kPrimaryBlue.withValues(alpha: 0.22),
            blurRadius: 28,
            offset: const Offset(0, 14),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 58,
                height: 58,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(18),
                  boxShadow: <BoxShadow>[
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.14),
                      blurRadius: 18,
                      offset: const Offset(0, 10),
                    ),
                  ],
                ),
                clipBehavior: Clip.antiAlias,
                child: Image.asset(kThermoAppIconAsset, fit: BoxFit.cover),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                  'ThermoSenseHub',
                  style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                    color: Colors.white,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          Center(
            child: Stack(
              alignment: Alignment.center,
              children: <Widget>[
                Container(
                  width: 238,
                  height: 238,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: RadialGradient(
                      colors: <Color>[
                        Colors.white.withValues(alpha: 0.34),
                        Colors.white.withValues(alpha: 0.03),
                      ],
                    ),
                  ),
                ),
                Transform.translate(
                  offset: const Offset(0, -8),
                  child: Container(
                    width: 280,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 18,
                      vertical: 16,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(28),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.22),
                      ),
                      boxShadow: <BoxShadow>[
                        BoxShadow(
                          color: kDarkBlueText.withValues(alpha: 0.2),
                          blurRadius: 30,
                          offset: const Offset(0, 22),
                        ),
                        BoxShadow(
                          color: Colors.white.withValues(alpha: 0.16),
                          blurRadius: 12,
                          offset: const Offset(0, -4),
                        ),
                      ],
                    ),
                    child: Column(children: <Widget>[const PopDeviceModel()]),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(24),
            ),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        status?.hasValidReading == true
                            ? '${status!.temperatureC.toStringAsFixed(1)} deg C'
                            : '--.- deg C',
                        style: Theme.of(context).textTheme.displaySmall
                            ?.copyWith(
                              color: kDarkBlueText,
                              fontWeight: FontWeight.w900,
                            ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        status?.hasValidReading == true
                            ? '${status!.temperatureF.toStringAsFixed(1)} deg F'
                            : '--.- deg F',
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(
                              color: kDarkBlueText.withValues(alpha: 0.72),
                              fontWeight: FontWeight.w700,
                            ),
                      ),
                    ],
                  ),
                ),
                Container(
                  width: 76,
                  height: 76,
                  decoration: BoxDecoration(
                    color: kPrimaryBlue.withValues(alpha: 0.08),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    status?.highTemp == true
                        ? Icons.warning_rounded
                        : Icons.thermostat_auto_rounded,
                    color: status?.statusColor ?? kPrimaryBlue,
                    size: 36,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Text(
            lastUpdatedAt == null
                ? 'Pull to refresh or tap Fetch Temperature.'
                : 'Last update: ${formatter(lastUpdatedAt!)}',
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: Colors.white.withValues(alpha: 0.88),
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class PopDeviceModel extends StatefulWidget {
  const PopDeviceModel({super.key});

  @override
  State<PopDeviceModel> createState() => _PopDeviceModelState();
}

class _PopDeviceModelState extends State<PopDeviceModel>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _scaleAnimation;
  late final Animation<double> _floatAnimation;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2200),
    )..repeat(reverse: true);

    _scaleAnimation = Tween<double>(
      begin: 0.98,
      end: 1.06,
    ).animate(CurvedAnimation(parent: _controller, curve: Curves.easeInOut));

    _floatAnimation = Tween<double>(
      begin: 4,
      end: -6,
    ).animate(CurvedAnimation(parent: _controller, curve: Curves.easeInOut));
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      child: Image.asset(kThermoDeviceAsset, height: 200, fit: BoxFit.contain),
      builder: (BuildContext context, Widget? child) {
        return Transform.translate(
          offset: Offset(0, _floatAnimation.value),
          child: Transform.scale(scale: _scaleAnimation.value, child: child),
        );
      },
    );
  }
}

class DeviceStatus {
  DeviceStatus({
    required this.temperatureC,
    required this.temperatureF,
    required this.hasValidReading,
    required this.highTemp,
    required this.status,
    required this.mode,
    required this.wifiConnected,
    required this.quickCheckMode,
    required this.batteryPercent,
    required this.staIp,
    required this.apIp,
  });

  factory DeviceStatus.fromJson(Map<String, dynamic> json) {
    return DeviceStatus(
      temperatureC: (json['temperature_c'] as num?)?.toDouble() ?? 0,
      temperatureF: (json['temperature_f'] as num?)?.toDouble() ?? 0,
      hasValidReading: json['has_valid_reading'] as bool? ?? false,
      highTemp: json['high_temp'] as bool? ?? false,
      status: json['status'] as String? ?? 'no_reading',
      mode: json['mode'] as String? ?? 'unknown',
      wifiConnected: json['wifi_connected'] as bool? ?? false,
      quickCheckMode: json['quick_check_mode'] as bool? ?? false,
      batteryPercent: (json['battery_percent'] as num?)?.toInt() ?? 0,
      staIp: json['sta_ip'] as String? ?? '--',
      apIp: json['ap_ip'] as String? ?? '--',
    );
  }

  final double temperatureC;
  final double temperatureF;
  final bool hasValidReading;
  final bool highTemp;
  final String status;
  final String mode;
  final bool wifiConnected;
  final bool quickCheckMode;
  final int batteryPercent;
  final String staIp;
  final String apIp;

  String get label {
    if (hasValidReading && temperatureC >= 39.0) {
      return 'VERY HIGH';
    }
    switch (status) {
      case 'low_temperature':
        return 'LOW';
      case 'high_temperature':
        return 'HIGH';
      case 'normal':
        return 'NORMAL';
      default:
        return 'NO READ';
    }
  }

  String get modeLabel {
    return mode
        .split('_')
        .map(
          (String part) => part.isEmpty
              ? part
              : '${part[0].toUpperCase()}${part.substring(1)}',
        )
        .join(' ');
  }

  Color get statusColor {
    switch (label) {
      case 'LOW':
        return kTealGreen;
      case 'HIGH':
        return const Color(0xFFFF7A59);
      case 'NORMAL':
        return kPrimaryBlue;
      default:
        return const Color(0xFF8B9BB8);
    }
  }
}

class TemperatureReading {
  TemperatureReading({
    required this.timestamp,
    required this.celsius,
    required this.fahrenheit,
    required this.state,
  });

  static TemperatureReading? fromStorage(String raw) {
    try {
      final Map<String, dynamic> json = jsonDecode(raw) as Map<String, dynamic>;
      return TemperatureReading(
        timestamp: DateTime.parse(json['timestamp'] as String),
        celsius: (json['celsius'] as num).toDouble(),
        fahrenheit: (json['fahrenheit'] as num).toDouble(),
        state: json['state'] as String,
      );
    } catch (_) {
      return null;
    }
  }

  final DateTime timestamp;
  final double celsius;
  final double fahrenheit;
  final String state;

  String toStorage() {
    return jsonEncode(<String, dynamic>{
      'timestamp': timestamp.toIso8601String(),
      'celsius': celsius,
      'fahrenheit': fahrenheit,
      'state': state,
    });
  }
}

class TemperatureStats {
  TemperatureStats({
    required this.average,
    required this.min,
    required this.max,
    required this.lowCount,
    required this.normalCount,
    required this.highCount,
  });

  factory TemperatureStats.fromReadings(List<TemperatureReading> readings) {
    if (readings.isEmpty) {
      return TemperatureStats(
        average: null,
        min: null,
        max: null,
        lowCount: 0,
        normalCount: 0,
        highCount: 0,
      );
    }

    double sum = 0;
    double minValue = readings.first.celsius;
    double maxValue = readings.first.celsius;
    int low = 0;
    int normal = 0;
    int high = 0;

    for (final TemperatureReading item in readings) {
      sum += item.celsius;
      if (item.celsius < minValue) {
        minValue = item.celsius;
      }
      if (item.celsius > maxValue) {
        maxValue = item.celsius;
      }

      switch (item.state) {
        case 'LOW':
          low++;
          break;
        case 'HIGH':
        case 'VERY HIGH':
          high++;
          break;
        case 'NORMAL':
          normal++;
          break;
      }
    }

    return TemperatureStats(
      average: sum / readings.length,
      min: minValue,
      max: maxValue,
      lowCount: low,
      normalCount: normal,
      highCount: high,
    );
  }

  final double? average;
  final double? min;
  final double? max;
  final int lowCount;
  final int normalCount;
  final int highCount;

  String get averageLabel =>
      average == null ? '--.- deg C' : '${average!.toStringAsFixed(1)} deg C';
  String get minLabel =>
      min == null ? '--.- deg C' : '${min!.toStringAsFixed(1)} deg C';
  String get maxLabel =>
      max == null ? '--.- deg C' : '${max!.toStringAsFixed(1)} deg C';
}
