import 'package:flutter/material.dart';
import '../../../utils/map_provider.dart';

/// App bar menu button for choosing the map provider.
class MapProviderMenuButton extends StatelessWidget {
  /// Current selected map provider.
  final MapProvider selectedMapProvider;

  /// Callback when a new map provider is selected.
  final void Function(MapProvider) onMapProviderSelected;

  const MapProviderMenuButton({
    super.key,
    required this.selectedMapProvider,
    required this.onMapProviderSelected,
  });

  /// Get icon for a map provider.
  IconData _getProviderIcon(MapProvider provider) {
    switch (provider) {
      case MapProvider.openStreetMap:
        return Icons.map;
      case MapProvider.googleSatellite:
        return Icons.satellite_alt;
      case MapProvider.esriWorldImagery:
        return Icons.satellite;
    }
  }

  @override
  Widget build(BuildContext context) {
    final primaryColor = Theme.of(context).colorScheme.primary;

    return PopupMenuButton<MapProvider>(
      icon: Icon(_getProviderIcon(selectedMapProvider)),
      tooltip: 'Change Map Provider',
      initialValue: selectedMapProvider,
      onSelected: onMapProviderSelected,
      itemBuilder: (context) => MapProvider.values.map((provider) {
        final isSelected = provider == selectedMapProvider;
        return PopupMenuItem<MapProvider>(
          value: provider,
          child: Row(
            children: [
              Icon(
                _getProviderIcon(provider),
                size: 18,
                color: isSelected ? primaryColor : null,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  provider.displayName,
                  style: TextStyle(
                    fontWeight: isSelected ? FontWeight.w600 : null,
                    color: isSelected ? primaryColor : null,
                  ),
                ),
              ),
              if (isSelected)
                Icon(Icons.check, size: 18, color: primaryColor),
            ],
          ),
        );
      }).toList(),
    );
  }
}
