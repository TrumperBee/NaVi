import 'package:flutter/material.dart';
import 'package:fl_chart/fl_chart.dart';

import '../services/firestore_service.dart';
import '../models/transport_models.dart';
import '../utils/constants.dart';
import '../utils/distance_formatter.dart';

/// The analytics dashboard reached from Settings.
///
/// Every number shown here comes from [TransportAnalytics]; when the account
/// has no recorded trips (or Firestore cannot be read) the screen says so
/// instead of substituting sample figures.
class AnalyticsDashboard extends StatefulWidget {
  const AnalyticsDashboard({super.key});

  @override
  State<AnalyticsDashboard> createState() => _AnalyticsDashboardState();
}

class _AnalyticsDashboardState extends State<AnalyticsDashboard> {
  final FirestoreService _firestoreService = FirestoreService();

  TransportAnalytics? _currentAnalytics;
  bool _isLoading = true;
  bool _loadFailed = false;

  @override
  void initState() {
    super.initState();
    _loadAnalytics();
  }

  Future<void> _loadAnalytics() async {
    setState(() {
      _isLoading = true;
      _loadFailed = false;
    });

    try {
      final now = DateTime.now();
      final analytics = await _firestoreService.getUserAnalytics(now);
      if (!mounted) return;
      setState(() {
        _currentAnalytics = analytics;
        _isLoading = false;
      });
    } catch (e) {
      debugPrint('Error loading analytics: $e');
      if (!mounted) return;
      setState(() {
        _currentAnalytics = null;
        _isLoading = false;
        _loadFailed = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final analytics = _currentAnalytics;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Your Transport Analytics'),
        backgroundColor: AppConstants.nairobiGreen,
        foregroundColor: Colors.white,
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'Refresh analytics',
            onPressed: _loadAnalytics,
          ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : analytics == null
              ? _buildEmptyState()
              : _buildDashboard(analytics),
    );
  }

  Widget _buildEmptyState() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.insights_outlined,
                size: 56, color: Colors.grey.shade500),
            const SizedBox(height: 16),
            Text(
              _loadFailed
                  ? 'Analytics are unavailable right now. Tap refresh to try again.'
                  : 'No transport analytics yet. Complete a journey and your '
                      'spending, routes and distance will appear here.',
              key: const Key('analyticsEmptyState'),
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 15, color: Colors.grey.shade700),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDashboard(TransportAnalytics analytics) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildSummaryCards(analytics),
          const SizedBox(height: 24),
          _buildSectionHeader('Monthly Transport Spending'),
          const SizedBox(height: 16),
          _buildSpendingChart(analytics),
          const SizedBox(height: 24),
          _buildSectionHeader('Most Used Routes'),
          const SizedBox(height: 16),
          _buildRoutesChart(analytics),
          const SizedBox(height: 24),
          _buildSectionHeader('Detailed Statistics'),
          const SizedBox(height: 16),
          _buildDetailedStats(analytics),
        ],
      ),
    );
  }

  Widget _buildSummaryCards(TransportAnalytics analytics) {
    return GridView.count(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      crossAxisCount: 2,
      crossAxisSpacing: 16,
      mainAxisSpacing: 16,
      childAspectRatio: 1.5,
      children: [
        _buildSummaryCard(
          'Total Spent',
          'KSh ${analytics.totalSpent.toStringAsFixed(0)}',
          Icons.attach_money,
          Colors.green,
        ),
        _buildSummaryCard(
          'Avg Fare',
          'KSh ${analytics.averageFare.toStringAsFixed(0)}',
          Icons.trending_up,
          Colors.blue,
        ),
        _buildSummaryCard(
          'Total Trips',
          analytics.totalTrips.toString(),
          Icons.directions_bus,
          Colors.orange,
        ),
        _buildSummaryCard(
          'Total Distance',
          DistanceFormatter.format(analytics.totalDistance.toDouble()),
          Icons.map,
          Colors.purple,
        ),
      ],
    );
  }

  Widget _buildSummaryCard(
      String title, String value, IconData icon, Color color) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        boxShadow: [
          BoxShadow(
            color: Colors.grey.withValues(alpha: 0.1),
            blurRadius: 8,
            spreadRadius: 2,
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Icon(icon, color: color, size: 24),
          const SizedBox(height: 8),
          Text(
            value,
            style: const TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.bold,
            ),
          ),
          Text(
            title,
            style: TextStyle(
              fontSize: 12,
              color: Colors.grey[600],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSectionHeader(String title) {
    return Text(
      title,
      style: const TextStyle(
        fontSize: 18,
        fontWeight: FontWeight.bold,
      ),
    );
  }

  Widget _buildChartCard({required Widget child}) {
    return Container(
      height: 200,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        boxShadow: [
          BoxShadow(
            color: Colors.grey.withValues(alpha: 0.1),
            blurRadius: 8,
            spreadRadius: 2,
          ),
        ],
      ),
      child: child,
    );
  }

  Widget _buildChartEmpty(String message) {
    return Center(
      child: Text(
        message,
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 13, color: Colors.grey[600]),
      ),
    );
  }

  Widget _buildSpendingChart(TransportAnalytics analytics) {
    final entries = analytics.dailySpending.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    if (entries.isEmpty) {
      return _buildChartCard(
        child: _buildChartEmpty('No spending recorded for this month.'),
      );
    }

    final values = [for (final entry in entries) entry.value];
    final labels = [for (final entry in entries) entry.key];
    final maxY = values.reduce((a, b) => a > b ? a : b);

    return _buildChartCard(
      child: BarChart(
        BarChartData(
          alignment: BarChartAlignment.spaceAround,
          maxY: maxY <= 0 ? 1 : maxY * 1.2,
          barTouchData: BarTouchData(
            enabled: true,
            touchTooltipData: BarTouchTooltipData(
              tooltipBgColor: Colors.grey[900],
              getTooltipItem: (group, groupIndex, rod, rodIndex) {
                return BarTooltipItem(
                  'KSh ${rod.toY.round()}',
                  const TextStyle(color: Colors.white),
                );
              },
            ),
          ),
          titlesData: FlTitlesData(
            show: true,
            bottomTitles: AxisTitles(
              sideTitles: SideTitles(
                showTitles: true,
                getTitlesWidget: (value, meta) {
                  if (value.toInt() >= 0 && value.toInt() < labels.length) {
                    return Text(
                      labels[value.toInt()],
                      style: const TextStyle(fontSize: 10),
                    );
                  }
                  return const Text('');
                },
              ),
            ),
            leftTitles: const AxisTitles(
              sideTitles: SideTitles(showTitles: false),
            ),
            rightTitles: const AxisTitles(
              sideTitles: SideTitles(showTitles: false),
            ),
            topTitles: const AxisTitles(
              sideTitles: SideTitles(showTitles: false),
            ),
          ),
          borderData: FlBorderData(show: false),
          barGroups: List.generate(values.length, (index) {
            return BarChartGroupData(
              x: index,
              barRods: [
                BarChartRodData(
                  toY: values[index],
                  color: AppConstants.nairobiGreen,
                  width: 18,
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(4),
                  ),
                ),
              ],
            );
          }),
        ),
      ),
    );
  }

  Widget _buildRoutesChart(TransportAnalytics analytics) {
    final entries = analytics.routeFrequency.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    if (entries.isEmpty) {
      return _buildChartCard(
        child: _buildChartEmpty('No routes recorded for this month.'),
      );
    }

    final labels = [for (final entry in entries) entry.key];
    final values = [for (final entry in entries) entry.value.toDouble()];
    final maxY = values.reduce((a, b) => a > b ? a : b);

    return _buildChartCard(
      child: BarChart(
        BarChartData(
          alignment: BarChartAlignment.spaceAround,
          maxY: maxY <= 0 ? 1 : maxY * 1.2,
          barTouchData: BarTouchData(
            enabled: true,
            touchTooltipData: BarTouchTooltipData(
              tooltipBgColor: Colors.grey[900],
              getTooltipItem: (group, groupIndex, rod, rodIndex) {
                return BarTooltipItem(
                  '${rod.toY.round()} trips',
                  const TextStyle(color: Colors.white),
                );
              },
            ),
          ),
          titlesData: FlTitlesData(
            show: true,
            bottomTitles: AxisTitles(
              sideTitles: SideTitles(
                showTitles: true,
                getTitlesWidget: (value, meta) {
                  if (value.toInt() >= 0 && value.toInt() < labels.length) {
                    return Text(
                      labels[value.toInt()],
                      style: const TextStyle(fontSize: 10),
                    );
                  }
                  return const Text('');
                },
              ),
            ),
            leftTitles: const AxisTitles(
              sideTitles: SideTitles(showTitles: false),
            ),
            rightTitles: const AxisTitles(
              sideTitles: SideTitles(showTitles: false),
            ),
            topTitles: const AxisTitles(
              sideTitles: SideTitles(showTitles: false),
            ),
          ),
          borderData: FlBorderData(show: false),
          barGroups: List.generate(values.length, (index) {
            return BarChartGroupData(
              x: index,
              barRods: [
                BarChartRodData(
                  toY: values[index],
                  color: Colors.blue,
                  width: 18,
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(4),
                  ),
                ),
              ],
            );
          }),
        ),
      ),
    );
  }

  Widget _buildDetailedStats(TransportAnalytics analytics) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        boxShadow: [
          BoxShadow(
            color: Colors.grey.withValues(alpha: 0.1),
            blurRadius: 8,
            spreadRadius: 2,
          ),
        ],
      ),
      child: Column(
        children: [
          _buildStatRow(
            'Most Used Route',
            analytics.mostUsedRoute ?? 'Not recorded',
          ),
          _buildStatRow(
            'Average Distance/Trip',
            DistanceFormatter.format(analytics.averageDistance.toDouble()),
          ),
          _buildStatRow('Total Trips', analytics.totalTrips.toString()),
          _buildStatRow(
            'Total Spent',
            'KSh ${analytics.totalSpent.toStringAsFixed(0)}',
          ),
          _buildStatRow('Data Last Updated', _formatNow()),
        ],
      ),
    );
  }

  String _formatNow() {
    final now = DateTime.now();
    String two(int value) => value.toString().padLeft(2, '0');
    return '${now.year}-${two(now.month)}-${two(now.day)} '
        '${two(now.hour)}:${two(now.minute)}';
  }

  Widget _buildStatRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: TextStyle(
              color: Colors.grey[600],
              fontSize: 14,
            ),
          ),
          Text(
            value,
            style: const TextStyle(
              fontWeight: FontWeight.bold,
              fontSize: 14,
            ),
          ),
        ],
      ),
    );
  }
}
