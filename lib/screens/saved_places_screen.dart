import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/constants.dart';
import '../features/journey/models/journey_models.dart';
import '../services/settings_service.dart';
import '../widgets/saved_destination_dialog.dart';

/// The "Saved" tab: the Home / Work / Campus places persisted by
/// [SettingsService].
///
/// Tapping a saved place hands it back to Home, which starts the normal
/// navigation flow. Each slot can also be set, edited or cleared here.
class SavedPlacesScreen extends StatelessWidget {
  final VoidCallback onBack;
  final ValueChanged<SavedDestination> onDestinationTap;

  const SavedPlacesScreen({
    super.key,
    required this.onBack,
    required this.onDestinationTap,
  });

  @override
  Widget build(BuildContext context) {
    // `watch` so setting, editing or clearing a slot rebuilds the list.
    context.watch<SettingsService>();

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          key: const Key('savedBackButton'),
          tooltip: 'Back to Home',
          icon: const Icon(Icons.arrow_back),
          onPressed: onBack,
        ),
        title: const Text('Saved places'),
        backgroundColor: AppConstants.nairobiGreen,
        foregroundColor: Colors.white,
      ),
      body: ListView(
        padding: const EdgeInsets.symmetric(vertical: 8),
        children: [
          for (final kind in SavedPlaceKind.values) ...[
            _SavedSlotTile(kind: kind, onDestinationTap: onDestinationTap),
            if (kind != SavedPlaceKind.values.last) const Divider(height: 0),
          ],
        ],
      ),
    );
  }
}

class _SavedSlotTile extends StatelessWidget {
  final SavedPlaceKind kind;
  final ValueChanged<SavedDestination> onDestinationTap;

  const _SavedSlotTile({required this.kind, required this.onDestinationTap});

  SavedDestinationType get _type {
    switch (kind) {
      case SavedPlaceKind.home:
        return SavedDestinationType.home;
      case SavedPlaceKind.work:
        return SavedDestinationType.work;
      case SavedPlaceKind.campus:
        return SavedDestinationType.campus;
    }
  }

  String get _title {
    switch (kind) {
      case SavedPlaceKind.home:
        return 'Home';
      case SavedPlaceKind.work:
        return 'Work';
      case SavedPlaceKind.campus:
        return 'Campus';
    }
  }

  IconData get _icon {
    switch (kind) {
      case SavedPlaceKind.home:
        return Icons.home;
      case SavedPlaceKind.work:
        return Icons.work;
      case SavedPlaceKind.campus:
        return Icons.school;
    }
  }

  void _openEditor(BuildContext context) {
    showDialog(
      context: context,
      builder: (_) => SavedDestinationDialog(type: _type),
    );
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsService>();
    final saved = settings.savedPlace(kind);

    if (saved == null) {
      return ListTile(
        key: ValueKey('savedSlot_${kind.legacyKey}_empty'),
        leading: CircleAvatar(
          backgroundColor: AppConstants.nairobiGreen.withValues(alpha: 0.1),
          child: Icon(_icon, color: AppConstants.nairobiGreen),
        ),
        title: Text('Set $_title'),
        subtitle: const Text('Tap to choose a place'),
        trailing: const Icon(Icons.add),
        onTap: () => _openEditor(context),
      );
    }

    return ListTile(
      key: ValueKey('savedSlot_${kind.legacyKey}'),
      leading: CircleAvatar(
        backgroundColor: AppConstants.nairobiGreen.withValues(alpha: 0.1),
        child: Icon(_icon, color: AppConstants.nairobiGreen),
      ),
      title: Text(
        _title,
        style: const TextStyle(fontWeight: FontWeight.w600),
      ),
      subtitle: Text(
        saved.label.isEmpty ? saved.coordinateText : saved.label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      onTap: () => onDestinationTap(
        SavedDestination(
          id: kind.legacyKey,
          label: saved.label.isEmpty ? _title : saved.label,
          latitude: saved.lat,
          longitude: saved.lng,
          type: _type,
        ),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            key: ValueKey('savedEdit_${kind.legacyKey}'),
            tooltip: 'Edit $_title',
            icon: const Icon(Icons.edit_outlined),
            onPressed: () => _openEditor(context),
          ),
          IconButton(
            key: ValueKey('savedClear_${kind.legacyKey}'),
            tooltip: 'Clear $_title',
            icon: const Icon(Icons.delete_outline),
            onPressed: () => settings.clearSavedPlace(kind),
          ),
        ],
      ),
    );
  }
}
