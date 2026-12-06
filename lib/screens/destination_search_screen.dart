import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart' hide DistanceCalculator;

import 'package:navi_app/utils/constants.dart';
import 'package:navi_app/data/nairobi_stages_seed.dart';
import 'package:navi_app/models/place_record.dart';
import 'package:navi_app/models/search_result.dart';
import 'package:navi_app/models/transport_models.dart';
import 'package:navi_app/services/corridor_resolver.dart';
import 'package:navi_app/services/distance_calculator.dart';
import 'package:navi_app/services/unified_search_index.dart';
import 'package:navi_app/utils/distance_formatter.dart';

class DestinationSearchScreen extends StatefulWidget {
  const DestinationSearchScreen({super.key});

  @override
  State<DestinationSearchScreen> createState() =>
      _DestinationSearchScreenState();
}

class _DestinationSearchScreenState extends State<DestinationSearchScreen> {
  final TextEditingController _destController = TextEditingController();

  /// One ranked list over both places and stages, produced by the same
  /// [UnifiedSearchIndex] the main overlay uses.
  List<UnifiedSearchHit> _results = [];

  Position? _currentPosition;
  String _locationStatus = 'Getting your location...';
  bool _isLoadingLocation = true;

  @override
  void initState() {
    super.initState();
    _getCurrentLocation();
  }

  Future<void> _getCurrentLocation() async {
    setState(() => _isLoadingLocation = true);

    try {
      bool serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) {
        setState(() {
          _locationStatus = 'Location disabled';
          _isLoadingLocation = false;
        });
        return;
      }

      LocationPermission permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
        if (permission == LocationPermission.denied) {
          setState(() {
            _locationStatus = 'Location permissions denied';
            _isLoadingLocation = false;
          });
          return;
        }
      }

      if (permission == LocationPermission.deniedForever) {
        setState(() {
          _locationStatus = 'Location permissions permanently denied';
          _isLoadingLocation = false;
        });
        return;
      }

      Position position = await Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.low,
        timeLimit: const Duration(seconds: 5),
      );

      setState(() {
        _currentPosition = position;
        _locationStatus = 'Your current location';
        _isLoadingLocation = false;
      });
      _refreshResults(_destController.text);
    } catch (e) {
      setState(() {
        _locationStatus = 'Using default location (CBD)';
        _isLoadingLocation = false;
      });
    }
  }

  void _searchDestination(String query) {
    _refreshResults(query);
  }

  void _refreshResults(String query) {
    final trimmed = query.trim();
    if (trimmed.isEmpty) {
      setState(() => _results = []);
      return;
    }

    final position = _currentPosition;
    final hits = UnifiedSearchIndex.search(
      trimmed,
      userLocation: position == null
          ? null
          : LatLng(position.latitude, position.longitude),
      limit: 20,
    );
    setState(() => _results = hits);
  }

  bool _hasMatatuRoute(UnifiedSearchHit hit) {
    if (hit.stage != null) return true;
    return CorridorResolver.findNearestCorridor(hit.lat, hit.lng) != null;
  }

  double _distanceToHit(UnifiedSearchHit hit) {
    if (_currentPosition == null) return 0;
    return DistanceCalculator.distanceMeters(
      LatLng(_currentPosition!.latitude, _currentPosition!.longitude),
      LatLng(hit.lat, hit.lng),
    );
  }

  String _getWalkingTimeToHit(UnifiedSearchHit hit) {
    if (_currentPosition == null) return '';

    final distance = _distanceToHit(hit);
    final seconds = DistanceCalculator.walkDurationForDistance(distance);

    if (seconds < 60) {
      return '$seconds sec walk';
    } else if (seconds < 3600) {
      return '${(seconds / 60).round()} min walk';
    } else {
      final hours = (seconds / 3600).floor();
      final minutes = ((seconds % 3600) / 60).round();
      return '$hours hr $minutes min walk';
    }
  }

  StageModel _toStageModel(StageData stage) {
    return StageModel(
      id: stage.id,
      name: stage.name,
      lat: stage.lat,
      lng: stage.lng,
      corridor: stage.corridorId,
      routes: stage.routeNumbers,
      area: stage.area,
      saccos: stage.saccos,
      averageFare: stage.averageFare,
      fullName: stage.fullName,
      placeId: stage.placeId,
    );
  }

  void _selectDestination(UnifiedSearchHit hit) {
    final destination = <String, dynamic>{
      'name': hit.label,
      'location': LatLng(hit.lat, hit.lng),
      if (hit.stage != null) 'stage': _toStageModel(hit.stage!),
      if (hit.place != null) 'place': hit.place,
    };

    if (_currentPosition != null) {
      Navigator.pop(context, {
        'start': {
          'name': 'Your Location',
          'location': LatLng(
            _currentPosition!.latitude,
            _currentPosition!.longitude,
          ),
          'isCurrentLocation': true,
        },
        'destination': destination,
        'routes': hit.stage?.routeNumbers ?? const <String>[],
      });
    } else {
      Navigator.pop(context, {
        'destination': destination,
        'routes': hit.stage?.routeNumbers ?? const <String>[],
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text("Plan Your Journey"),
        backgroundColor: AppConstants.nairobiGreen,
        foregroundColor: Colors.white,
        elevation: 0,
      ),
      body: Column(
        children: [
          // THE INPUT BOXES (Google Maps Style)
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.white,
              boxShadow: [
                BoxShadow(
                  color: Colors.grey.withValues(alpha: 0.1),
                  blurRadius: 4,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            child: Column(
              children: [
                // Starting Point (Your Location)
                Row(
                  children: [
                    Container(
                      width: 24,
                      height: 24,
                      decoration: const BoxDecoration(
                        color: Colors.blue,
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.my_location,
                        color: Colors.white,
                        size: 16,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: Colors.grey[50],
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: Colors.grey[200]!),
                        ),
                        child: Row(
                          children: [
                            if (_isLoadingLocation)
                              const SizedBox(
                                width: 16,
                                height: 16,
                                child:
                                    CircularProgressIndicator(strokeWidth: 2),
                              )
                            else
                              Expanded(
                                child: Text(
                                  _locationStatus,
                                  style: const TextStyle(color: Colors.black87),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),

                // Connecting line
                Padding(
                  padding: const EdgeInsets.only(left: 11, top: 4, bottom: 4),
                  child: Row(
                    children: [
                      Container(width: 2, height: 20, color: Colors.grey[300]),
                    ],
                  ),
                ),

                // Destination Point
                Row(
                  children: [
                    Container(
                      width: 24,
                      height: 24,
                      decoration: const BoxDecoration(
                        color: Colors.red,
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.location_on,
                        color: Colors.white,
                        size: 16,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Container(
                        decoration: BoxDecoration(
                          color: Colors.grey[50],
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: Colors.grey[200]!),
                        ),
                        child: TextField(
                          controller: _destController,
                          autofocus: true,
                          decoration: const InputDecoration(
                            hintText: "Where are you going?",
                            hintStyle: TextStyle(color: Colors.grey),
                            border: InputBorder.none,
                            contentPadding: EdgeInsets.all(12),
                          ),
                          onChanged: _searchDestination,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),

          // Quick suggestions
          if (_destController.text.isEmpty)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Popular Destinations',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.bold,
                      color: Colors.grey,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      _buildSuggestionChip('Karen'),
                      _buildSuggestionChip('Westlands'),
                      _buildSuggestionChip('Githurai'),
                      _buildSuggestionChip('Kibera'),
                      _buildSuggestionChip('Airport'),
                      _buildSuggestionChip('Nyeri'),
                      _buildSuggestionChip('Embu'),
                      _buildSuggestionChip('Langata'),
                    ],
                  ),
                ],
              ),
            ),

          // RESULTS LIST
          Expanded(
            child: _destController.text.isEmpty
                ? const Center(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.search, size: 64, color: Colors.grey),
                        SizedBox(height: 16),
                        Text(
                          'Search for your destination',
                          style: TextStyle(color: Colors.grey),
                        ),
                      ],
                    ),
                  )
                : _results.isEmpty
                    ? const Center(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              Icons.location_off,
                              size: 64,
                              color: Colors.grey,
                            ),
                            SizedBox(height: 16),
                            Text(
                              'No places or stages found',
                              style: TextStyle(color: Colors.grey),
                            ),
                            SizedBox(height: 8),
                            Text(
                              'Try a different name or check spelling',
                              style: TextStyle(
                                color: Colors.grey,
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                      )
                    : ListView.builder(
                        itemCount: _results.length,
                        itemBuilder: (context, index) {
                          final hit = _results[index];
                          final isStage = hit.stage != null;
                          final hasMatatu = _hasMatatuRoute(hit);
                          final distance = _distanceToHit(hit);

                          return Card(
                            margin: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 4,
                            ),
                            child: ListTile(
                              contentPadding: const EdgeInsets.all(12),
                              leading: Container(
                                padding: const EdgeInsets.all(8),
                                decoration: BoxDecoration(
                                  color: AppConstants.nairobiGreen
                                      .withValues(alpha: 0.1),
                                  shape: BoxShape.circle,
                                ),
                                child: Icon(
                                  isStage ? Icons.directions_bus : Icons.place,
                                  color: AppConstants.nairobiGreen,
                                  size: 20,
                                ),
                              ),
                              title: Text(
                                hit.label,
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              subtitle: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const SizedBox(height: 4),
                                  Text(
                                    _subtitleFor(hit),
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: Colors.grey[600],
                                    ),
                                  ),
                                  if (hit.stage != null &&
                                      hit.stage!.routeNumbers.isNotEmpty)
                                    Text(
                                      'Routes: ${hit.stage!.routeNumbers.take(3).join(', ')}'
                                      '${hit.stage!.routeNumbers.length > 3 ? '...' : ''}',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: Colors.grey[600],
                                      ),
                                    ),
                                  if (!hasMatatu)
                                    Text(
                                      '${SearchResult.noMatatuRouteLabel} · '
                                      'Walk or Car available',
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: Colors.orange[800],
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                  if (_currentPosition != null)
                                    Text(
                                      _getWalkingTimeToHit(hit),
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: Colors.blue[700],
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                ],
                              ),
                              trailing: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  if (_currentPosition != null)
                                    Text(
                                      DistanceFormatter.format(distance),
                                      style: const TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                  const Icon(
                                    Icons.arrow_forward_ios,
                                    size: 14,
                                    color: Colors.grey,
                                  ),
                                ],
                              ),
                              onTap: () => _selectDestination(hit),
                            ),
                          );
                        },
                      ),
          ),
        ],
      ),
    );
  }

  String _subtitleFor(UnifiedSearchHit hit) {
    final stage = hit.stage;
    if (stage != null) {
      final corridor = stage.displayCorridor;
      return corridor.isEmpty ? 'Stage' : 'Stage · $corridor';
    }
    return 'Place${_placeTypeSuffix(hit.place?.type)}';
  }

  String _placeTypeSuffix(PlaceType? type) {
    return switch (type) {
      PlaceType.area => ' · Neighbourhood',
      PlaceType.institution => ' · Institution',
      PlaceType.landmark => ' · Landmark',
      PlaceType.building => ' · Building',
      null => '',
    };
  }

  Widget _buildSuggestionChip(String label) {
    return FilterChip(
      label: Text(label),
      onSelected: (selected) {
        setState(() {
          _destController.text = label;
          _searchDestination(label);
        });
      },
      backgroundColor: Colors.grey[100],
      selectedColor: AppConstants.nairobiGreen.withValues(alpha: 0.2),
      labelStyle: const TextStyle(fontSize: 13),
    );
  }

  @override
  void dispose() {
    _destController.dispose();
    super.dispose();
  }
}
