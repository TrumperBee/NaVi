import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../core/constants.dart';
import '../models/journey_record.dart';
import '../services/settings_service.dart';

/// The "Journeys" tab: every completed trip persisted by [SettingsService],
/// newest first.
///
/// This is the screen the bottom navigation's Journeys tab opens. It replaces
/// the old behaviour of sending "History" to the Profile screen, so the label
/// and the destination now agree.
class JourneysScreen extends StatelessWidget {
  /// Text shown before the traveller has completed a trip.
  static const String emptyMessage =
      'No journeys yet. Complete a trip and it will appear here.';

  /// Returns to the Home tab. Owned by the Home shell, which hosts this
  /// screen as a tab rather than a pushed route.
  final VoidCallback onBack;

  const JourneysScreen({super.key, required this.onBack});

  @override
  Widget build(BuildContext context) {
    final records = context.watch<SettingsService>().journeyRecords;

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          key: const Key('journeysBackButton'),
          tooltip: 'Back to Home',
          icon: const Icon(Icons.arrow_back),
          onPressed: onBack,
        ),
        title: const Text('Journeys'),
        backgroundColor: AppConstants.nairobiGreen,
        foregroundColor: Colors.white,
      ),
      body: records.isEmpty
          ? const _EmptyJourneys()
          : ListView.separated(
              padding: const EdgeInsets.symmetric(vertical: 8),
              itemCount: records.length,
              separatorBuilder: (_, __) => const Divider(height: 0),
              itemBuilder: (context, index) => _JourneyRow(
                key: ValueKey('journeyRow_$index'),
                record: records[index],
              ),
            ),
    );
  }
}

class _EmptyJourneys extends StatelessWidget {
  const _EmptyJourneys();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.route_outlined,
              size: 56,
              color: Colors.grey.shade500,
            ),
            const SizedBox(height: 16),
            Text(
              JourneysScreen.emptyMessage,
              key: const Key('journeysEmptyState'),
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 15, color: Colors.grey.shade700),
            ),
          ],
        ),
      ),
    );
  }
}

class _JourneyRow extends StatelessWidget {
  final JourneyRecord record;

  const _JourneyRow({super.key, required this.record});

  @override
  Widget build(BuildContext context) {
    final destination = record.destinationLabel.trim().isEmpty
        ? 'Destination'
        : record.destinationLabel;
    final origin = record.originLabel.trim().isEmpty
        ? 'Current location'
        : record.originLabel;
    final date = DateFormat('d MMM yyyy · HH:mm').format(record.date);

    return ListTile(
      leading: CircleAvatar(
        backgroundColor: AppConstants.nairobiGreen.withValues(alpha: 0.1),
        child:
            const Icon(Icons.directions_bus, color: AppConstants.nairobiGreen),
      ),
      title: Text(
        destination,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontWeight: FontWeight.w600),
      ),
      subtitle: Text(
        'From $origin\n$date · ${record.distanceKm.toStringAsFixed(1)} km',
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      isThreeLine: true,
      trailing: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Text(
            'KSh ${record.fareKsh}',
            style: const TextStyle(
              fontWeight: FontWeight.bold,
              color: AppConstants.nairobiGreen,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            '${record.durationMinutes} min',
            style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
          ),
        ],
      ),
    );
  }
}
