import 'dart:io';
import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:dart_mavlink/mavlink.dart';
import 'package:dart_mavlink/dialects/common.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:disk_space/disk_space.dart';

void main() {
  runApp(MissionWaypointApp());
}

class MissionWaypointApp extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Mission Waypoint Reader',
      theme: ThemeData(
        primarySwatch: Colors.green,
        visualDensity: VisualDensity.adaptivePlatformDensity,
      ),
      home: MissionReaderScreen(),
      debugShowCheckedModeBanner: false,
    );
  }
}

// ============================================================================
// HYBRID TILE PROVIDER - Uses bundled tiles (zoom 5-10) + cached tiles (11+)
// ============================================================================

class HybridOfflineTileProvider extends TileProvider {
  static final DefaultCacheManager _cache = DefaultCacheManager();
  
  static const int maxBundledZoom = 10;
  static const int minBundledZoom = 5;
  
  final bool offlineMode;
  final String mapType;
  
  HybridOfflineTileProvider({
    this.offlineMode = false,
    this.mapType = 'hybrid',
  });

  @override
  ImageProvider getImage(TileCoordinates coordinates, TileLayer options) {
    final zoom = coordinates.z.round();
    
    // Use bundled assets for low zoom levels (5-10)
    if (zoom >= minBundledZoom && zoom <= maxBundledZoom) {
      return _getBundledTileProvider(coordinates);
    }
    
    // For high zoom (11+), use cached network tiles
    if (offlineMode) {
      return _getCachedTileProvider(coordinates);
    } else {
      return _getNetworkTileProvider(coordinates);
    }
  }
  
  ImageProvider _getBundledTileProvider(TileCoordinates coords) {
    final path = 'assets/maptiles/${coords.z.round()}/${coords.x}/${coords.y}.png';
    return AssetImage(path);
  }
  
  ImageProvider _getCachedTileProvider(TileCoordinates coords) {
    final url = _getTileUrl(coords, mapType);
    return CachedNetworkImageProvider(url, cacheManager: _cache);
  }
  
  ImageProvider _getNetworkTileProvider(TileCoordinates coords) {
    final url = _getTileUrl(coords, mapType);
    return CachedNetworkImageProvider(url, cacheManager: _cache);
  }
  
  String _getTileUrl(TileCoordinates coords, String type) {
    final x = coords.x;
    final y = coords.y;
    final z = coords.z.round();
    
    switch (type) {
      case 'satellite':
        return 'https://mt1.google.com/vt/lyrs=s&x=$x&y=$y&z=$z';
      case 'street':
        return 'https://mt1.google.com/vt/lyrs=m&x=$x&y=$y&z=$z';
      case 'hybrid':
      default:
        return 'https://mt1.google.com/vt/lyrs=y&x=$x&y=$y&z=$z';
    }
  }
}

// ============================================================================
// REGIONAL CACHE MANAGER
// ============================================================================

class MapRegion {
  final String name;
  final LatLngBounds bounds;
  final String description;
  
  MapRegion({
    required this.name,
    required this.bounds,
    required this.description,
  });
  
  int estimateTileCount({required List<int> zoomLevels}) {
    int total = 0;
    for (int zoom in zoomLevels) {
      total += _getTilesInBounds(zoom);
    }
    return total;
  }
  
  int _getTilesInBounds(int zoom) {
    int minX = _lonToTileX(bounds.west, zoom);
    int maxX = _lonToTileX(bounds.east, zoom);
    int minY = _latToTileY(bounds.north, zoom);
    int maxY = _latToTileY(bounds.south, zoom);
    return (maxX - minX + 1) * (maxY - minY + 1);
  }
  
  int _lonToTileX(double lon, int zoom) {
    return ((lon + 180.0) / 360.0 * (1 << zoom)).floor();
  }
  
  int _latToTileY(double lat, int zoom) {
    double latRad = lat * math.pi / 180.0;
    return ((1.0 - (math.log(math.tan(latRad) + (1 / math.cos(latRad))) / math.pi)) / 2.0 * (1 << zoom)).floor();
  }
}

class USFlyingRegions {
  static final List<MapRegion> regions = [
    MapRegion(
      name: 'Oklahoma - Stillwater',
      bounds: LatLngBounds(LatLng(35.9, -97.3), LatLng(36.3, -96.9)),
      description: 'Stillwater and surrounding areas',
    ),
    MapRegion(
      name: 'Oklahoma - OKC Metro',
      bounds: LatLngBounds(LatLng(35.3, -97.8), LatLng(35.8, -97.2)),
      description: 'Oklahoma City metro area',
    ),
    MapRegion(
      name: 'Oklahoma - Tulsa',
      bounds: LatLngBounds(LatLng(35.9, -96.3), LatLng(36.4, -95.7)),
      description: 'Tulsa metro area',
    ),
    MapRegion(
      name: 'Southern California',
      bounds: LatLngBounds(LatLng(32.5, -119.0), LatLng(35.5, -116.0)),
      description: 'Los Angeles, San Diego area',
    ),
    MapRegion(
      name: 'San Francisco Bay',
      bounds: LatLngBounds(LatLng(37.0, -123.0), LatLng(39.0, -121.0)),
      description: 'SF Bay Area, Sacramento',
    ),
    MapRegion(
      name: 'Texas - DFW',
      bounds: LatLngBounds(LatLng(32.5, -97.5), LatLng(33.5, -96.5)),
      description: 'Dallas/Fort Worth',
    ),
    MapRegion(
      name: 'Florida - Miami',
      bounds: LatLngBounds(LatLng(25.5, -80.8), LatLng(26.5, -79.8)),
      description: 'Miami, Fort Lauderdale',
    ),
    MapRegion(
      name: 'New York City',
      bounds: LatLngBounds(LatLng(40.5, -74.3), LatLng(41.0, -73.7)),
      description: 'NYC metro area',
    ),
  ];
}

class RegionalCacheManager {
  static final DefaultCacheManager _cache = DefaultCacheManager();
  final void Function(double progress, String status)? onProgress;
  bool _isCancelled = false;
  
  RegionalCacheManager({this.onProgress});
  
  void cancel() => _isCancelled = true;
  
  Future<CacheDownloadResult> downloadRegion({
    required MapRegion region,
    required List<int> zoomLevels,
    required String mapType,
  }) async {
    _isCancelled = false;
    int totalTiles = 0;
    int downloadedTiles = 0;
    int skippedTiles = 0;
    
    for (int zoom in zoomLevels) {
      totalTiles += region.estimateTileCount(zoomLevels: [zoom]);
    }
    
    onProgress?.call(0.0, 'Starting: $totalTiles tiles');
    
    for (int zoom in zoomLevels) {
      if (_isCancelled) break;
      
      final tiles = _getTilesInBounds(
        region.bounds.south, region.bounds.north,
        region.bounds.west, region.bounds.east, zoom
      );
      
      for (var tile in tiles) {
        if (_isCancelled) break;
        
        final url = _getTileUrl(tile[0], tile[1], zoom, mapType);
        
        try {
          var fileInfo = await _cache.getFileFromCache(url);
          if (fileInfo != null) {
            skippedTiles++;
          } else {
            await _cache.downloadFile(url);
            downloadedTiles++;
          }
          
          onProgress?.call(
            (downloadedTiles + skippedTiles) / totalTiles,
            'Z$zoom: ${downloadedTiles + skippedTiles}/$totalTiles',
          );
        } catch (e) {
          print('Failed tile: $e');
        }
        
        if (downloadedTiles % 50 == 0) {
          await Future.delayed(Duration(milliseconds: 50));
        }
      }
    }
    
    return CacheDownloadResult(
      totalTiles: totalTiles,
      downloadedTiles: downloadedTiles,
      skippedTiles: skippedTiles,
      cancelled: _isCancelled,
    );
  }
  
  List<List<int>> _getTilesInBounds(double minLat, double maxLat, double minLon, double maxLon, int zoom) {
    List<List<int>> tiles = [];
    int minX = ((minLon + 180.0) / 360.0 * (1 << zoom)).floor();
    int maxX = ((maxLon + 180.0) / 360.0 * (1 << zoom)).floor();
    double latRad = minLat * math.pi / 180.0;
    int maxY = ((1.0 - (math.log(math.tan(latRad) + (1 / math.cos(latRad))) / math.pi)) / 2.0 * (1 << zoom)).floor();
    latRad = maxLat * math.pi / 180.0;
    int minY = ((1.0 - (math.log(math.tan(latRad) + (1 / math.cos(latRad))) / math.pi)) / 2.0 * (1 << zoom)).floor();
    
    for (int x = minX; x <= maxX; x++) {
      for (int y = minY; y <= maxY; y++) {
        tiles.add([x, y]);
      }
    }
    return tiles;
  }
  
  String _getTileUrl(int x, int y, int z, String mapType) {
    switch (mapType) {
      case 'satellite': return 'https://mt1.google.com/vt/lyrs=s&x=$x&y=$y&z=$z';
      case 'street': return 'https://mt1.google.com/vt/lyrs=m&x=$x&y=$y&z=$z';
      default: return 'https://mt1.google.com/vt/lyrs=y&x=$x&y=$y&z=$z';
    }
  }
}

class CacheDownloadResult {
  final int totalTiles;
  final int downloadedTiles;
  final int skippedTiles;
  final bool cancelled;
  
  CacheDownloadResult({
    required this.totalTiles,
    required this.downloadedTiles,
    required this.skippedTiles,
    required this.cancelled,
  });
  
  String get summary => cancelled
      ? 'Cancelled: ${downloadedTiles + skippedTiles}/$totalTiles cached'
      : 'Complete: $downloadedTiles new, $skippedTiles already cached';
}

// ============================================================================
// REGIONAL DOWNLOAD DIALOG
// ============================================================================

class RegionDownloadDialog extends StatefulWidget {
  final String mapType;
  
  RegionDownloadDialog({required this.mapType});
  
  @override
  _RegionDownloadDialogState createState() => _RegionDownloadDialogState();
}

class _RegionDownloadDialogState extends State<RegionDownloadDialog> {
  MapRegion? _selectedRegion;
  List<int> _selectedZooms = [13, 14, 15, 16, 17];
  bool _isDownloading = false;
  double _progress = 0.0;
  String _statusText = '';
  RegionalCacheManager? _cacheManager;
  double? _availableStorageGB;
  
  @override
  void initState() {
    super.initState();
    _checkStorage();
  }
  
  Future<void> _checkStorage() async {
    try {
      double? freeSpace = await DiskSpace.getFreeDiskSpace;
      if (mounted && freeSpace != null) {
        setState(() {
          _availableStorageGB = freeSpace / 1024; // Convert MB to GB
        });
      }
    } catch (e) {
      print('Could not check storage: $e');
    }
  }
  
  @override
  Widget build(BuildContext context) {
    return Dialog(
      child: Container(
        padding: EdgeInsets.all(20),
        constraints: BoxConstraints(maxWidth: 500, maxHeight: 650),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.download_for_offline, color: Colors.green, size: 28),
                SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'Download Map Region',
                    style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                  ),
                ),
                IconButton(
                  icon: Icon(Icons.close),
                  onPressed: () => Navigator.pop(context),
                ),
              ],
            ),
            
            if (_availableStorageGB != null) ...[
              SizedBox(height: 8),
              Container(
                padding: EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: Colors.blue[50],
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  children: [
                    Icon(Icons.sd_storage, size: 16, color: Colors.blue[700]),
                    SizedBox(width: 8),
                    Text(
                      'Available: ${_availableStorageGB!.toStringAsFixed(1)} GB',
                      style: TextStyle(fontSize: 12, color: Colors.blue[900]),
                    ),
                  ],
                ),
              ),
            ],
            
            SizedBox(height: 16),
            
            if (!_isDownloading) ...[
              Text('Select Region:', style: TextStyle(fontWeight: FontWeight.bold)),
              SizedBox(height: 8),
              Expanded(
                child: ListView.builder(
                  itemCount: USFlyingRegions.regions.length,
                  itemBuilder: (context, index) {
                    final region = USFlyingRegions.regions[index];
                    final isSelected = _selectedRegion == region;
                    final tileCount = region.estimateTileCount(zoomLevels: _selectedZooms);
                    final estimatedMB = (tileCount * 15 / 1024).toStringAsFixed(1);
                    
                    return Card(
                      color: isSelected ? Colors.green[50] : null,
                      margin: EdgeInsets.only(bottom: 8),
                      child: ListTile(
                        title: Text(region.name, style: TextStyle(fontWeight: FontWeight.bold)),
                        subtitle: Text(
                          '${region.description}\n~$tileCount tiles (~$estimatedMB MB)',
                          style: TextStyle(fontSize: 12),
                        ),
                        isThreeLine: true,
                        selected: isSelected,
                        leading: Radio<MapRegion>(
                          value: region,
                          groupValue: _selectedRegion,
                          onChanged: (value) {
                            setState(() => _selectedRegion = value);
                          },
                        ),
                        onTap: () {
                          setState(() => _selectedRegion = region);
                        },
                      ),
                    );
                  },
                ),
              ),
              
              SizedBox(height: 12),
              
              Text('Zoom Levels (higher = more detail):', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
              SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: List.generate(8, (i) {
                  final zoom = 13 + i;
                  final isSelected = _selectedZooms.contains(zoom);
                  return FilterChip(
                    label: Text('Z$zoom', style: TextStyle(fontSize: 12)),
                    selected: isSelected,
                    selectedColor: Colors.green[100],
                    onSelected: (selected) {
                      setState(() {
                        if (selected) {
                          _selectedZooms.add(zoom);
                        } else {
                          _selectedZooms.remove(zoom);
                        }
                        _selectedZooms.sort();
                      });
                    },
                  );
                }),
              ),
              
              SizedBox(height: 16),
              
              Row(
                children: [
                  Expanded(
                    child: ElevatedButton.icon(
                      onPressed: _selectedRegion == null || _selectedZooms.isEmpty
                          ? null
                          : _startDownload,
                      icon: Icon(Icons.download),
                      label: Text('Download Region'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.green,
                        foregroundColor: Colors.white,
                        padding: EdgeInsets.symmetric(vertical: 12),
                      ),
                    ),
                  ),
                ],
              ),
            ] else ...[
              Expanded(
                child: Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      SizedBox(
                        width: 80,
                        height: 80,
                        child: CircularProgressIndicator(
                          value: _progress,
                          strokeWidth: 8,
                          color: Colors.green,
                        ),
                      ),
                      SizedBox(height: 24),
                      Text(
                        '${(_progress * 100).toInt()}%',
                        style: TextStyle(fontSize: 32, fontWeight: FontWeight.bold),
                      ),
                      SizedBox(height: 8),
                      Text(_statusText, style: TextStyle(fontSize: 14)),
                      SizedBox(height: 24),
                      ElevatedButton.icon(
                        onPressed: () {
                          _cacheManager?.cancel();
                          setState(() => _isDownloading = false);
                        },
                        icon: Icon(Icons.stop),
                        label: Text('Cancel Download'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.red,
                          foregroundColor: Colors.white,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
  
  Future<void> _startDownload() async {
    if (_selectedRegion == null) return;
    
    // Check if enough storage
    if (_availableStorageGB != null) {
      final estimatedGB = (_selectedRegion!.estimateTileCount(zoomLevels: _selectedZooms) * 15 / 1024 / 1024);
      if (estimatedGB > _availableStorageGB! * 0.8) {
        showDialog(
          context: context,
          builder: (context) => AlertDialog(
            title: Text('Low Storage'),
            content: Text('This download may require ${estimatedGB.toStringAsFixed(1)} GB but you only have ${_availableStorageGB!.toStringAsFixed(1)} GB available.'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text('Cancel'),
              ),
              TextButton(
                onPressed: () {
                  Navigator.pop(context);
                  _proceedWithDownload();
                },
                child: Text('Continue Anyway'),
              ),
            ],
          ),
        );
        return;
      }
    }
    
    _proceedWithDownload();
  }
  
  Future<void> _proceedWithDownload() async {
    setState(() {
      _isDownloading = true;
      _progress = 0.0;
      _statusText = 'Preparing...';
    });
    
    _cacheManager = RegionalCacheManager(
      onProgress: (progress, status) {
        if (mounted) {
          setState(() {
            _progress = progress;
            _statusText = status;
          });
        }
      },
    );
    
    final result = await _cacheManager!.downloadRegion(
      region: _selectedRegion!,
      zoomLevels: _selectedZooms,
      mapType: widget.mapType,
    );
    
    if (mounted) {
      Navigator.pop(context);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('✓ ${result.summary}'),
          duration: Duration(seconds: 3),
          backgroundColor: result.cancelled ? Colors.orange : Colors.green,
        ),
      );
    }
  }
}

// ============================================================================
// Custom painter for offline waypoint view
// ============================================================================

class WaypointMapPainter extends CustomPainter {
  final List<MissionWaypoint> waypoints;
  final double minLat, maxLat, minLon, maxLon;

  WaypointMapPainter({
    required this.waypoints,
    required this.minLat,
    required this.maxLat,
    required this.minLon,
    required this.maxLon,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final bgPaint = Paint()..color = Colors.grey[300]!;
    canvas.drawRect(Rect.fromLTWH(0, 0, size.width, size.height), bgPaint);

    if (waypoints.isEmpty) return;

    double latRange = maxLat - minLat;
    double lonRange = maxLon - minLon;
    if (latRange == 0) latRange = 0.001;
    if (lonRange == 0) lonRange = 0.001;
    
    Offset latLonToOffset(double lat, double lon) {
      double x = ((lon - minLon) / lonRange) * size.width;
      double y = ((maxLat - lat) / latRange) * size.height;
      return Offset(x, y);
    }

    final pathPaint = Paint()
      ..color = Colors.blue.withOpacity(0.7)
      ..strokeWidth = 3
      ..style = PaintingStyle.stroke;

    for (int i = 0; i < waypoints.length - 1; i++) {
      if (waypoints[i].command == 16) {
        final start = latLonToOffset(waypoints[i].latitude, waypoints[i].longitude);
        final end = latLonToOffset(waypoints[i + 1].latitude, waypoints[i + 1].longitude);
        canvas.drawLine(start, end, pathPaint);
      }
    }

    for (var wp in waypoints) {
      final pos = latLonToOffset(wp.latitude, wp.longitude);
      final isHome = wp.sequence == 0;
      final isInvalidHome = isHome && wp.latitude.abs() < 0.0001 && wp.longitude.abs() < 0.0001;
      
      final wpPaint = Paint()
        ..color = isHome ? (isInvalidHome ? Colors.red : Colors.blue) : (wp.current ? Colors.orange : Colors.green)
        ..style = PaintingStyle.fill;
      canvas.drawCircle(pos, 8, wpPaint);

      final borderPaint = Paint()
        ..color = Colors.white
        ..strokeWidth = 2
        ..style = PaintingStyle.stroke;
      canvas.drawCircle(pos, 8, borderPaint);

      final textPainter = TextPainter(
        text: TextSpan(
          text: isHome ? (isInvalidHome ? '!' : 'H') : '${wp.sequence}',
          style: TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.bold),
        ),
        textDirection: TextDirection.ltr,
      );
      textPainter.layout();
      textPainter.paint(canvas, Offset(pos.dx - textPainter.width / 2, pos.dy - textPainter.height / 2));
    }
  }

  @override
  bool shouldRepaint(WaypointMapPainter oldDelegate) => true;
}

// ============================================================================
// MAIN SCREEN (WITH NEW FEATURES INTEGRATED)
// ============================================================================

class MissionReaderScreen extends StatefulWidget {
  @override
  _MissionReaderScreenState createState() => _MissionReaderScreenState();
}

class _MissionReaderScreenState extends State<MissionReaderScreen> {
  late MissionReader _missionReader;
  final MapController _mapController = MapController();
  
  List<MissionWaypoint> _waypoints = [];
  List<DiscoveredDrone> _discoveredDrones = [];
  String _status = 'Scanning for drones...';
  bool _isConnected = false;
  bool _isRequesting = false;
  bool _isScanning = false;
  bool _showMap = true;
  bool _useOfflineView = false;
  bool _isDownloadingTiles = false;
  double _downloadProgress = 0.0;
  String _selectedMapType = 'hybrid';
  bool _autoCacheEnabled = true;
  bool _offlineMode = false;  // NEW: Offline mode toggle
  Timer? _cacheDelayTimer;
  LatLngBounds? _lastCachedBounds;
  int _totalTilesCached = 0;

  @override
  void initState() {
    super.initState();
    
    _missionReader = MissionReader();
    _autoLoadSavedArea();
    
    _missionReader.waypointsStream.listen((waypoints) {
      if (mounted) {
        setState(() => _waypoints = waypoints);
        if (waypoints.isNotEmpty) {
          _centerMapOnWaypoints();
          _autoPreDownloadMapTiles();
        }
      }
    });
    
    _missionReader.statusStream.listen((status) {
      if (mounted) setState(() => _status = status);
    });
    
    _missionReader.connectionStream.listen((connected) {
      if (mounted) setState(() => _isConnected = connected);
    });
    
    _missionReader.discoveredDronesStream.listen((drones) {
      if (mounted) {
        setState(() {
          _discoveredDrones = drones.where((drone) {
            if (drone.systemId == 255 || drone.systemId == 42) return false;
            if (drone.vehicleType.contains('GCS')) return false;
            return true;
          }).toList();
          
          _isScanning = _missionReader.isDiscovering;
          if (_discoveredDrones.isNotEmpty && !_isConnected) {
            _status = 'Found ${_discoveredDrones.length} drone(s)';
          }
        });
      }
    });
  }

  Future<void> _autoLoadSavedArea() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _totalTilesCached = prefs.getInt('total_tiles_cached') ?? 0;
      _offlineMode = prefs.getBool('offline_mode') ?? false;
      
      if (_totalTilesCached > 0 && mounted) {
        setState(() {
          _status = 'Cached tiles: $_totalTilesCached | Base map: Zoom 5-10';
        });
      }
    } catch (e) {
      print('Error loading saved area: $e');
    }
  }

  void _onMapMoveEnd() {
    if (!_autoCacheEnabled || !_showMap || _waypoints.isEmpty || _offlineMode) return;
    _cacheDelayTimer?.cancel();
    _cacheDelayTimer = Timer(Duration(seconds: 1), () {
      _cacheCurrentVisibleArea();
    });
  }

  Future<void> _cacheCurrentVisibleArea() async {
    if (_isDownloadingTiles) return;
    
    final bounds = _mapController.camera.visibleBounds;
    final zoom = _mapController.camera.zoom;
    
    if (_lastCachedBounds != null && _boundsAreSimilar(bounds, _lastCachedBounds!)) {
      return;
    }
    
    _lastCachedBounds = bounds;
    
    double minLat = bounds.south;
    double maxLat = bounds.north;
    double minLon = bounds.west;
    double maxLon = bounds.east;
    
    double latPadding = (maxLat - minLat) * 0.5;
    double lonPadding = (maxLon - minLon) * 0.5;
    minLat -= latPadding;
    maxLat += latPadding;
    minLon -= lonPadding;
    maxLon += lonPadding;
    
    int currentZoom = zoom.round();
    List<int> zoomLevels = [
      math.max(currentZoom - 1, 11),  // Start from 11 since 5-10 are bundled
      currentZoom,
      math.min(currentZoom + 1, 19),
    ].toSet().toList();
    
    _downloadTilesForBounds(minLat, maxLat, minLon, maxLon, zoomLevels: zoomLevels, showNotification: false);
  }

  bool _boundsAreSimilar(LatLngBounds a, LatLngBounds b) {
    const threshold = 0.001;
    return (a.north - b.north).abs() < threshold &&
           (a.south - b.south).abs() < threshold &&
           (a.east - b.east).abs() < threshold &&
           (a.west - b.west).abs() < threshold;
  }

  Future<void> _autoPreDownloadMapTiles() async {
    if (_waypoints.isEmpty || _isDownloadingTiles) return;

    final missionWaypoints = _waypoints.where((wp) {
      if (wp.sequence == 0 && wp.latitude.abs() < 0.0001 && wp.longitude.abs() < 0.0001) {
        return false;
      }
      return true;
    }).toList();
    
    if (missionWaypoints.isEmpty) return;

    double minLat = missionWaypoints.first.latitude;
    double maxLat = missionWaypoints.first.latitude;
    double minLon = missionWaypoints.first.longitude;
    double maxLon = missionWaypoints.first.longitude;
    
    for (var wp in missionWaypoints) {
      if (wp.latitude < minLat) minLat = wp.latitude;
      if (wp.latitude > maxLat) maxLat = wp.latitude;
      if (wp.longitude < minLon) minLon = wp.longitude;
      if (wp.longitude > maxLon) maxLon = wp.longitude;
    }
    
    double latPadding = (maxLat - minLat) * 1.0;
    double lonPadding = (maxLon - minLon) * 1.0;
    minLat -= latPadding;
    maxLat += latPadding;
    minLon -= lonPadding;
    maxLon += lonPadding;

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setDouble('cache_minLat', minLat);
      await prefs.setDouble('cache_maxLat', maxLat);
      await prefs.setDouble('cache_minLon', minLon);
      await prefs.setDouble('cache_maxLon', maxLon);
    } catch (e) {
      print('Error saving bounds: $e');
    }

    // Cache zoom 11-19 (since 5-10 are bundled)
    List<int> zoomLevels = [11, 12, 13, 14, 15, 16, 17, 18, 19];
    _downloadTilesForBounds(minLat, maxLat, minLon, maxLon, zoomLevels: zoomLevels, showNotification: true);
  }

  Future<void> _downloadTilesForBounds(
    double minLat, 
    double maxLat, 
    double minLon, 
    double maxLon,
    {List<int>? zoomLevels, bool showNotification = true}
  ) async {
    if (_isDownloadingTiles) return;

    setState(() {
      _isDownloadingTiles = true;
      _downloadProgress = 0.0;
    });

    try {
      zoomLevels ??= [11, 12, 13, 14, 15, 16, 17, 18, 19];
      
      int totalTiles = 0;
      int downloadedTiles = 0;
      int skippedTiles = 0;

      Map<int, List<List<int>>> tilesByZoom = {};
      for (int zoom in zoomLevels) {
        var tiles = _getTilesInBounds(minLat, maxLat, minLon, maxLon, zoom);
        tilesByZoom[zoom] = tiles;
        totalTiles += tiles.length;
      }

      for (int zoom in zoomLevels) {
        var tiles = tilesByZoom[zoom]!;
        
        for (var tile in tiles) {
          if (!_isDownloadingTiles) break;
          
          List<String> tileUrls = [
            'https://mt1.google.com/vt/lyrs=y&x=${tile[0]}&y=${tile[1]}&z=$zoom',
            'https://mt1.google.com/vt/lyrs=s&x=${tile[0]}&y=${tile[1]}&z=$zoom',
          ];
          
          bool success = false;
          for (String url in tileUrls) {
            try {
              var fileInfo = await DefaultCacheManager().getFileFromCache(url);
              if (fileInfo != null) {
                skippedTiles++;
                success = true;
                break;
              }
              
              await DefaultCacheManager().downloadFile(url);
              success = true;
              break;
            } catch (e) {
              continue;
            }
          }
          
          if (success) {
            downloadedTiles++;
            if (mounted) {
              setState(() {
                _downloadProgress = downloadedTiles / totalTiles;
              });
            }
          }
        }
      }

      if (mounted) {
        setState(() {
          _isDownloadingTiles = false;
          _totalTilesCached += (downloadedTiles - skippedTiles);
        });
        
        try {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setInt('total_tiles_cached', _totalTilesCached);
        } catch (e) {}
        
        if (showNotification && mounted) {
          setState(() {
            _status = 'Cached $downloadedTiles tiles (Total: $_totalTilesCached)';
          });
        }
      }
    } catch (e) {
      print('Caching error: $e');
      if (mounted) {
        setState(() {
          _isDownloadingTiles = false;
        });
      }
    }
  }

  List<List<int>> _getTilesInBounds(double minLat, double maxLat, double minLon, double maxLon, int zoom) {
    List<List<int>> tiles = [];
    
    int minX = _lonToTileX(minLon, zoom);
    int maxX = _lonToTileX(maxLon, zoom);
    int minY = _latToTileY(maxLat, zoom);
    int maxY = _latToTileY(minLat, zoom);
    
    int tileCount = (maxX - minX + 1) * (maxY - minY + 1);
    if (tileCount > 50000) {
      maxX = minX + 200;
      maxY = minY + 200;
    }
    
    for (int x = minX; x <= maxX; x++) {
      for (int y = minY; y <= maxY; y++) {
        tiles.add([x, y]);
      }
    }
    
    return tiles;
  }

  int _lonToTileX(double lon, int zoom) {
    return ((lon + 180.0) / 360.0 * (1 << zoom)).floor();
  }

  int _latToTileY(double lat, int zoom) {
    double latRad = lat * math.pi / 180.0;
    return ((1.0 - (math.log(math.tan(latRad) + (1 / math.cos(latRad))) / math.pi)) / 2.0 * (1 << zoom)).floor();
  }

  Future<void> _clearCache() async {
    try {
      await DefaultCacheManager().emptyCache();
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt('total_tiles_cached', 0);
      
      setState(() {
        _totalTilesCached = 0;
        _lastCachedBounds = null;
        _status = 'Cache cleared (base map zoom 5-10 remains)';
      });
    } catch (e) {
      setState(() {
        _status = 'Error clearing cache: $e';
      });
    }
  }

  void _centerMapOnWaypoints() {
    if (_waypoints.isEmpty) return;
    
    final missionWaypoints = _waypoints.where((wp) {
      if (wp.sequence == 0 && wp.latitude.abs() < 0.0001 && wp.longitude.abs() < 0.0001) {
        return false;
      }
      return true;
    }).toList();
    
    if (missionWaypoints.isEmpty) return;
    
    double minLat = missionWaypoints.first.latitude;
    double maxLat = missionWaypoints.first.latitude;
    double minLon = missionWaypoints.first.longitude;
    double maxLon = missionWaypoints.first.longitude;
    
    for (var wp in missionWaypoints) {
      if (wp.latitude < minLat) minLat = wp.latitude;
      if (wp.latitude > maxLat) maxLat = wp.latitude;
      if (wp.longitude < minLon) minLon = wp.longitude;
      if (wp.longitude > maxLon) maxLon = wp.longitude;
    }
    
    double latPadding = (maxLat - minLat) * 0.2;
    double lonPadding = (maxLon - minLon) * 0.2;
    
    var bounds = LatLngBounds(
      LatLng(minLat - latPadding, minLon - lonPadding),
      LatLng(maxLat + latPadding, maxLon + lonPadding),
    );
    
    Future.delayed(Duration(milliseconds: 100), () {
      _mapController.fitCamera(
        CameraFit.bounds(
          bounds: bounds,
          padding: EdgeInsets.all(50),
        ),
      );
    });
  }

  @override
  void dispose() {
    _cacheDelayTimer?.cancel();
    _missionReader.dispose().catchError((error) {});
    super.dispose();
  }

  Future<void> _startDroneDiscovery() async {
    setState(() {
      _isScanning = true;
      _status = 'Restarting discovery...';
    });
    
    try {
      await _missionReader.restartDiscovery();
      setState(() => _status = 'Scanning for drones...');
    } catch (e) {
      setState(() {
        _status = 'Discovery restart failed: $e';
        _isScanning = false;
      });
    }
  }

  Future<void> _connectToDrone(DiscoveredDrone drone) async {
    if (!_isConnected) {
      await _missionReader.connectToDrone(drone);
    }
  }

  void _disconnect() {
    _missionReader.disconnect();
    setState(() => _status = 'Disconnected - scanning for drones...');
  }

  Future<void> _requestMission() async {
    if (_isConnected && !_isRequesting) {
      setState(() => _isRequesting = true);
      await _missionReader.requestMission();
      Timer(Duration(seconds: 3), () {
        if (mounted) setState(() => _isRequesting = false);
      });
    }
  }

  Widget _buildHeader() {
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [Colors.green, Colors.green[700]!],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      padding: EdgeInsets.all(24),
      child: Column(
        children: [
          Icon(Icons.flight, size: 48, color: Colors.white),
          SizedBox(height: 16),
          Text(
            'Mission Waypoint Reader',
            style: TextStyle(fontSize: 28, fontWeight: FontWeight.bold, color: Colors.white),
          ),
          Text(
            'Base map: Zoom 5-10 bundled | Cached: $_totalTilesCached tiles',
            style: TextStyle(fontSize: 14, color: Colors.white70),
          ),
          SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                _offlineMode ? Icons.wifi_off : Icons.wifi,
                color: _offlineMode ? Colors.orange[200] : Colors.green[200],
                size: 16,
              ),
              SizedBox(width: 8),
              Text(
                _offlineMode ? 'OFFLINE MODE' : 'ONLINE MODE',
                style: TextStyle(
                  color: _offlineMode ? Colors.orange[200] : Colors.green[200],
                  fontWeight: FontWeight.bold,
                  fontSize: 12,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildConnectionPanel() {
    return Card(
      margin: EdgeInsets.all(16),
      child: Padding(
        padding: EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 12,
                  height: 12,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: _isConnected ? Colors.green : (_isScanning ? Colors.orange : Colors.red),
                  ),
                ),
                SizedBox(width: 8),
                Text(
                  _isConnected ? 'Connected' : (_isScanning ? 'Scanning...' : 'Disconnected'),
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                Spacer(),
                Flexible(
                  child: Text(
                    _status,
                    style: TextStyle(color: Colors.grey[600], fontSize: 12),
                    textAlign: TextAlign.right,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
            SizedBox(height: 16),
            if (_isConnected) ...[
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  ElevatedButton(
                    onPressed: _disconnect,
                    child: Text('Disconnect'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.red,
                      foregroundColor: Colors.white,
                    ),
                  ),
                  ElevatedButton.icon(
                    onPressed: !_isRequesting ? _requestMission : null,
                    icon: _isRequesting 
                      ? SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                        )
                      : Icon(Icons.download, size: 18),
                    label: Text(_isRequesting ? 'Requesting...' : 'Get Mission'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.blue,
                      foregroundColor: Colors.white,
                    ),
                  ),
                  ElevatedButton.icon(
                    onPressed: () async {
                      final newMode = !_offlineMode;
                      setState(() => _offlineMode = newMode);
                      final prefs = await SharedPreferences.getInstance();
                      await prefs.setBool('offline_mode', newMode);
                    },
                    icon: Icon(_offlineMode ? Icons.wifi_off : Icons.wifi, size: 18),
                    label: Text(_offlineMode ? 'Go Online' : 'Go Offline'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: _offlineMode ? Colors.orange : Colors.green,
                      foregroundColor: Colors.white,
                    ),
                  ),
                  ElevatedButton.icon(
                    onPressed: () {
                      showDialog(
                        context: context,
                        builder: (context) => RegionDownloadDialog(mapType: _selectedMapType),
                      );
                    },
                    icon: Icon(Icons.download_for_offline, size: 18),
                    label: Text('Download Region'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.purple,
                      foregroundColor: Colors.white,
                    ),
                  ),
                  ElevatedButton.icon(
                    onPressed: () {
                      setState(() => _autoCacheEnabled = !_autoCacheEnabled);
                    },
                    icon: Icon(_autoCacheEnabled ? Icons.auto_awesome : Icons.auto_awesome_outlined, size: 18),
                    label: Text(_autoCacheEnabled ? 'Auto ON' : 'Auto OFF'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: _autoCacheEnabled ? Colors.green : Colors.grey,
                      foregroundColor: Colors.white,
                    ),
                  ),
                  ElevatedButton.icon(
                    onPressed: _clearCache,
                    icon: Icon(Icons.delete_sweep, size: 18),
                    label: Text('Clear Cache'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.orange,
                      foregroundColor: Colors.white,
                    ),
                  ),
                ],
              ),
              if (_isDownloadingTiles) ...[
                SizedBox(height: 8),
                Container(
                  padding: EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: Colors.purple[50],
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Colors.purple[200]!),
                  ),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          value: _downloadProgress,
                          color: Colors.purple,
                        ),
                      ),
                      SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Caching tiles: ${(_downloadProgress * 100).toInt()}%',
                          style: TextStyle(fontSize: 12, color: Colors.purple[900]),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ] else ...[
              _buildDiscoveredDronesList(),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildDiscoveredDronesList() {
    if (_discoveredDrones.isEmpty) {
      return Container(
        padding: EdgeInsets.all(20),
        child: Column(
          children: [
            Icon(Icons.search, size: 48, color: Colors.grey[400]),
            SizedBox(height: 12),
            Text('Scanning for drones...', style: TextStyle(fontSize: 16, color: Colors.grey[600])),
            SizedBox(height: 16),
            LinearProgressIndicator(),
            SizedBox(height: 12),
            ElevatedButton.icon(
              onPressed: _startDroneDiscovery,
              icon: Icon(Icons.refresh),
              label: Text('Restart Discovery'),
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.orange,
                foregroundColor: Colors.white,
              ),
            ),
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text('Discovered Drones:', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            Spacer(),
            IconButton(
              onPressed: _startDroneDiscovery,
              icon: Icon(Icons.refresh),
              tooltip: 'Rescan',
            ),
          ],
        ),
        SizedBox(height: 12),
        ...(_discoveredDrones.map((drone) => _buildDroneCard(drone)).toList()),
      ],
    );
  }

  Widget _buildDroneCard(DiscoveredDrone drone) {
    return Card(
      margin: EdgeInsets.only(bottom: 8),
      child: ListTile(
        leading: CircleAvatar(
          backgroundColor: Colors.green[100],
          child: Icon(Icons.flight, color: Colors.green[700]),
        ),
        title: Text('System ${drone.systemId} (${drone.vehicleType})', style: TextStyle(fontWeight: FontWeight.bold)),
        subtitle: Text('${drone.address}:${drone.port}', style: TextStyle(fontSize: 12)),
        trailing: ElevatedButton(
          onPressed: () => _connectToDrone(drone),
          child: Text('Connect'),
          style: ElevatedButton.styleFrom(
            backgroundColor: Colors.green,
            foregroundColor: Colors.white,
          ),
        ),
      ),
    );
  }

  Widget _buildOfflineMapView() {
    final missionWaypoints = _waypoints.where((wp) {
      if (wp.sequence == 0 && wp.latitude.abs() < 0.0001 && wp.longitude.abs() < 0.0001) {
        return false;
      }
      return true;
    }).toList();
    
    if (missionWaypoints.isEmpty) {
      return Container(
        height: 400,
        child: Center(child: Text('No valid waypoints')),
      );
    }
    
    double minLat = missionWaypoints.first.latitude;
    double maxLat = missionWaypoints.first.latitude;
    double minLon = missionWaypoints.first.longitude;
    double maxLon = missionWaypoints.first.longitude;
    
    for (var wp in missionWaypoints) {
      if (wp.latitude < minLat) minLat = wp.latitude;
      if (wp.latitude > maxLat) maxLat = wp.latitude;
      if (wp.longitude < minLon) minLon = wp.longitude;
      if (wp.longitude > maxLon) maxLon = wp.longitude;
    }
    
    double latPadding = (maxLat - minLat) * 0.2;
    double lonPadding = (maxLon - minLon) * 0.2;
    minLat -= latPadding;
    maxLat += latPadding;
    minLon -= lonPadding;
    maxLon += lonPadding;
    
    return Container(
      height: 400,
      decoration: BoxDecoration(
        color: Colors.grey[100],
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.grey[300]!),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: CustomPaint(
          painter: WaypointMapPainter(
            waypoints: _waypoints,
            minLat: minLat,
            maxLat: maxLat,
            minLon: minLon,
            maxLon: maxLon,
          ),
        ),
      ),
    );
  }

  Widget _buildMapView() {
    if (_waypoints.isEmpty) {
      return Container(
        height: 400,
        child: Center(child: Text('No waypoints loaded')),
      );
    }

    return Stack(
      children: [
        _buildMapWidget(),
        Positioned(
          top: 8,
          right: 8,
          left: 8,
          child: Container(
            padding: EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: _offlineMode ? Colors.orange[50] : Colors.blue[50],
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: _offlineMode ? Colors.orange[300]! : Colors.blue[300]!),
            ),
            child: Row(
              children: [
                Icon(
                  _offlineMode ? Icons.wifi_off : Icons.cloud_done,
                  color: _offlineMode ? Colors.orange[700] : Colors.blue[700],
                  size: 18,
                ),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _offlineMode 
                        ? 'Offline Mode: Using bundled (Z5-10) & cached tiles only'
                        : 'Online Mode: Auto-caching enabled',
                    style: TextStyle(
                      fontSize: 11,
                      color: _offlineMode ? Colors.orange[900] : Colors.blue[900],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildMapWidget() {
    String tileUrl;
    String userAgent = 'com.example.mission_waypoint_reader';
    
    switch (_selectedMapType) {
      case 'satellite':
        tileUrl = 'https://mt1.google.com/vt/lyrs=s&x={x}&y={y}&z={z}';
        break;
      case 'street':
        tileUrl = 'https://mt1.google.com/vt/lyrs=m&x={x}&y={y}&z={z}';
        break;
      case 'hybrid':
        tileUrl = 'https://mt1.google.com/vt/lyrs=y&x={x}&y={y}&z={z}';
        break;
      default:
        tileUrl = 'https://tile.openstreetmap.org/{z}/{x}/{y}.png';
        break;
    }

    List<Marker> markers = _waypoints.map((waypoint) {
      final isHome = waypoint.sequence == 0;
      final isInvalidHome = isHome && waypoint.latitude.abs() < 0.0001 && waypoint.longitude.abs() < 0.0001;
      
      final markerColor = isHome 
          ? (isInvalidHome ? Colors.red : Colors.blue)
          : (waypoint.current ? Colors.orange : Colors.green);
      final markerIcon = isHome ? Icons.home : _getWaypointIcon(waypoint.command);
      
      return Marker(
        width: 80,
        height: 80,
        point: LatLng(waypoint.latitude, waypoint.longitude),
        child: Column(
          children: [
            Container(
              padding: EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: markerColor,
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white, width: 2),
                boxShadow: [BoxShadow(color: Colors.black26, blurRadius: 4, offset: Offset(0, 2))],
              ),
              child: Icon(markerIcon, color: Colors.white, size: 20),
            ),
            Container(
              margin: EdgeInsets.only(top: 2),
              padding: EdgeInsets.symmetric(horizontal: 4, vertical: 2),
              decoration: BoxDecoration(
                color: Colors.black87,
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(
                isHome ? (isInvalidHome ? 'NO GPS' : 'HOME') : '${waypoint.sequence}',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: isInvalidHome ? 8 : 10,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ],
        ),
      );
    }).toList();

    List<LatLng> waypointPath = _waypoints
        .where((wp) => wp.command == 16)
        .map((wp) => LatLng(wp.latitude, wp.longitude))
        .toList();

    return Container(
      height: 400,
      decoration: BoxDecoration(
        color: Colors.grey[200],
        borderRadius: BorderRadius.circular(12),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: FlutterMap(
          mapController: _mapController,
          options: MapOptions(
            initialCenter: LatLng(
              _waypoints.firstWhere(
                (wp) => !(wp.sequence == 0 && wp.latitude.abs() < 0.0001 && wp.longitude.abs() < 0.0001), 
                orElse: () => _waypoints.first
              ).latitude,
              _waypoints.firstWhere(
                (wp) => !(wp.sequence == 0 && wp.latitude.abs() < 0.0001 && wp.longitude.abs() < 0.0001), 
                orElse: () => _waypoints.first
              ).longitude,
            ),
            initialZoom: 15,
            minZoom: 5,
            maxZoom: 20,
            backgroundColor: Colors.grey[300]!,
            onMapEvent: (event) {
              if (event is MapEventMoveEnd) {
                _onMapMoveEnd();
              }
            },
          ),
          children: [
            TileLayer(
              urlTemplate: tileUrl,
              userAgentPackageName: userAgent,
              tileProvider: HybridOfflineTileProvider(
                offlineMode: _offlineMode,
                mapType: _selectedMapType,
              ),
              errorTileCallback: (tile, error, stackTrace) {},
              maxZoom: 20,
            ),
            PolylineLayer(
              polylines: [
                Polyline(
                  points: waypointPath,
                  strokeWidth: 3,
                  color: Colors.blue.withOpacity(0.7),
                  borderStrokeWidth: 2,
                  borderColor: Colors.white,
                ),
              ],
            ),
            MarkerLayer(markers: markers),
          ],
        ),
      ),
    );
  }

  IconData _getWaypointIcon(int command) {
    switch (command) {
      case 22: return Icons.flight_takeoff;
      case 21: return Icons.flight_land;
      case 20: return Icons.home;
      case 18:
      case 19:
      case 17: return Icons.loop;
      default: return Icons.place;
    }
  }

  Widget _buildWaypointsPanel() {
    return Card(
      margin: EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: Padding(
        padding: EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text('Mission Waypoints', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
                Spacer(),
                if (_waypoints.isNotEmpty) ...[
                  Container(
                    padding: EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: Colors.blue[50],
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: Colors.blue[200]!),
                    ),
                    child: DropdownButton<String>(
                      value: _selectedMapType,
                      underline: SizedBox(),
                      isDense: true,
                      icon: Icon(Icons.map, size: 16, color: Colors.blue[700]),
                      style: TextStyle(fontSize: 12, color: Colors.blue[700]),
                      items: [
                        DropdownMenuItem(value: 'hybrid', child: Text('Hybrid')),
                        DropdownMenuItem(value: 'satellite', child: Text('Satellite')),
                        DropdownMenuItem(value: 'street', child: Text('Street')),
                      ],
                      onChanged: (value) {
                        if (value != null) {
                          setState(() => _selectedMapType = value);
                        }
                      },
                    ),
                  ),
                  SizedBox(width: 8),
                  IconButton(
                    onPressed: () {
                      setState(() => _useOfflineView = !_useOfflineView);
                    },
                    icon: Icon(_useOfflineView ? Icons.wifi : Icons.wifi_off),
                    tooltip: _useOfflineView ? 'Online Map' : 'Offline View',
                  ),
                  IconButton(
                    onPressed: () {
                      setState(() => _showMap = !_showMap);
                    },
                    icon: Icon(_showMap ? Icons.list : Icons.map),
                    tooltip: _showMap ? 'Show List' : 'Show Map',
                  ),
                ],
                Container(
                  padding: EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    color: Colors.green,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    '${_waypoints.length} Waypoints',
                    style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            ),
            SizedBox(height: 16),
            if (_waypoints.isEmpty)
              _buildEmptyState()
            else if (_showMap)
              (_useOfflineView ? _buildOfflineMapView() : _buildMapView())
            else
              _buildWaypointsList(),
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyState() {
    return Container(
      height: 200,
      child: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.flight_land, size: 64, color: Colors.grey[400]),
            SizedBox(height: 16),
            Text('No waypoints loaded', style: TextStyle(fontSize: 18, color: Colors.grey[600])),
          ],
        ),
      ),
    );
  }

  Widget _buildWaypointsList() {
    return ListView.builder(
      shrinkWrap: true,
      physics: NeverScrollableScrollPhysics(),
      itemCount: _waypoints.length,
      itemBuilder: (context, index) => _buildWaypointCard(_waypoints[index]),
    );
  }

  Widget _buildWaypointCard(MissionWaypoint waypoint) {
    final isHome = waypoint.sequence == 0;
    final isInvalidHome = isHome && waypoint.latitude.abs() < 0.0001 && waypoint.longitude.abs() < 0.0001;
    
    return Card(
      margin: EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: isHome 
                          ? (isInvalidHome ? [Colors.red, Colors.red[700]!] : [Colors.blue, Colors.blue[700]!])
                          : [Colors.green, Colors.green[700]!],
                    ),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    children: [
                      if (isHome) ...[
                        Icon(isInvalidHome ? Icons.gps_off : Icons.home, color: Colors.white, size: 16),
                        SizedBox(width: 4),
                      ],
                      Text(
                        isHome ? (isInvalidHome ? 'HOME (No GPS)' : 'HOME') : 'WP #${waypoint.sequence}',
                        style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                      ),
                    ],
                  ),
                ),
                Spacer(),
                Container(
                  padding: EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                  decoration: BoxDecoration(
                    color: Colors.blue[50],
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: Colors.blue[200]!),
                  ),
                  child: Text(
                    waypoint.commandName,
                    style: TextStyle(color: Colors.blue[700], fontSize: 12, fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
            SizedBox(height: 12),
            Row(
              children: [
                Expanded(child: _buildCoordinate('Latitude', '${waypoint.latitude.toStringAsFixed(6)}°')),
                Expanded(child: _buildCoordinate('Longitude', '${waypoint.longitude.toStringAsFixed(6)}°')),
                Expanded(child: _buildCoordinate('Altitude', '${waypoint.altitude.toStringAsFixed(1)} m')),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCoordinate(String label, String value) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label.toUpperCase(),
          style: TextStyle(fontSize: 11, color: Colors.grey[600], fontWeight: FontWeight.w600),
        ),
        SizedBox(height: 4),
        Text(value, style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, fontFamily: 'monospace')),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Column(
        children: [
          _buildHeader(),
          Expanded(
            child: SingleChildScrollView(
              child: Column(
                children: [
                  _buildConnectionPanel(),
                  _buildWaypointsPanel(),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ============================================================================
// MissionReader and related classes (SAME AS ORIGINAL)
// ============================================================================

class MissionReader {
  late MavlinkParser _parser;
  StreamSubscription<MavlinkFrame>? _parserSubscription;
  RawDatagramSocket? _socket;
  final List<MissionWaypoint> _waypoints = [];
  final Map<String, DiscoveredDrone> _discoveredDrones = {};
  final Set<int> _processedHeartbeats = {};
  
  String _host = '127.0.0.1';
  int _port = 5760;
  int _systemId = 255;
  int _componentId = 1;
  int _targetSystem = 1;
  int _targetComponent = 1;
  int _sequenceCounter = 0;
  
  final List<int> _discoveryPorts = [14550, 14551, 5760, 5761];
  Timer? _discoveryCleanupTimer;
  Timer? _heartbeatTimer;
  Timer? _missionTimeoutTimer;
  Timer? _missionRequestRetryTimer;
  Timer? _heartbeatDeduplicationTimer;
  
  int _expectedMissionCount = 0;
  bool _isConnected = false;
  bool _wasConnectedViaHeartbeat = false;
  bool _isDownloading = false;
  bool _isDiscovering = false;
  bool _isDisposed = false;
  
  final StreamController<List<MissionWaypoint>> _waypointsController = 
      StreamController<List<MissionWaypoint>>.broadcast();
  final StreamController<String> _statusController = 
      StreamController<String>.broadcast();
  final StreamController<bool> _connectionController = 
      StreamController<bool>.broadcast();
  final StreamController<List<DiscoveredDrone>> _discoveredDronesController = 
      StreamController<List<DiscoveredDrone>>.broadcast();

  Stream<List<MissionWaypoint>> get waypointsStream => _waypointsController.stream;
  Stream<String> get statusStream => _statusController.stream;
  Stream<bool> get connectionStream => _connectionController.stream;
  Stream<List<DiscoveredDrone>> get discoveredDronesStream => _discoveredDronesController.stream;
  bool get isDiscovering => _isDiscovering;

  MissionReader() {
    _initializeMavlink();
    startDiscovery();
    
    _heartbeatDeduplicationTimer = Timer.periodic(Duration(seconds: 2), (timer) {
      _processedHeartbeats.clear();
    });
  }

  void _initializeMavlink() {
    _parserSubscription?.cancel();
    var dialect = MavlinkDialectCommon();
    _parser = MavlinkParser(dialect);
    _parserSubscription = _parser.stream.listen(_handleMavlinkMessage);
  }

  Future<void> restartDiscovery() async {
    await _stopDiscovery();
    _discoveredDrones.clear();
    _processedHeartbeats.clear();
    if (!_discoveredDronesController.isClosed) {
      _discoveredDronesController.add([]);
    }
    await Future.delayed(Duration(milliseconds: 2000));
    await startDiscovery();
  }

  Future<void> startDiscovery() async {
    if (_isDiscovering) {
      await _stopDiscovery();
      await Future.delayed(Duration(milliseconds: 500));
    }
    
    _isDiscovering = true;
    if (!_statusController.isClosed) {
      _statusController.add('Starting drone discovery...');
    }
    
    _discoveryCleanupTimer?.cancel();
    _discoveryCleanupTimer = Timer.periodic(Duration(seconds: 2), (timer) async {
      if (!_isDiscovering || _isConnected) {
        timer.cancel();
        return;
      }
      await _performDiscoveryScan();
      if (timer.tick % 5 == 0) {
        _cleanupOldDrones();
      }
    });
    
    await _performDiscoveryScan();
  }

  Future<void> _performDiscoveryScan() async {
    List<RawDatagramSocket> tempSockets = [];
    
    try {
      for (int port in _discoveryPorts) {
        try {
          var socket = await RawDatagramSocket.bind(
            InternetAddress.anyIPv4,
            port,
            reuseAddress: false,
          );
          
          socket.broadcastEnabled = true;
          socket.listen(
            (event) {
              if (event == RawSocketEvent.read) {
                Datagram? datagram = socket.receive();
                if (datagram != null) {
                  _handleDiscoveryData(datagram, port);
                }
              }
            },
            onError: (error) => {},
            cancelOnError: false,
          );
          
          tempSockets.add(socket);
        } catch (e) {}
      }
      
      await Future.delayed(Duration(milliseconds: 1500));
      
    } finally {
      for (var socket in tempSockets) {
        try {
          socket.close();
        } catch (e) {}
      }
      tempSockets.clear();
      await Future.delayed(Duration(milliseconds: 100));
    }
  }

  void _handleDiscoveryData(Datagram datagram, int port) {
    try {
      var address = datagram.address.address;
      var sourcePort = datagram.port;
      
      var tempParser = MavlinkParser(MavlinkDialectCommon());
      StreamSubscription<MavlinkFrame>? tempSub;
      bool hasProcessed = false;
      bool subscriptionCancelled = false;
      
      tempSub = tempParser.stream.listen(
        (frame) {
          if (!hasProcessed && frame.message is Heartbeat) {
            hasProcessed = true;
            
            int heartbeatHash = Object.hash(frame.systemId, frame.componentId, address, sourcePort);
            
            if (!_processedHeartbeats.contains(heartbeatHash)) {
              _processedHeartbeats.add(heartbeatHash);
              
              var heartbeat = frame.message as Heartbeat;
              _addDiscoveredDrone(
                systemId: frame.systemId,
                componentId: frame.componentId,
                address: address,
                port: sourcePort,
                heartbeat: heartbeat,
              );
            }
          }
          
          if (!subscriptionCancelled) {
            subscriptionCancelled = true;
            tempSub?.cancel();
          }
        },
        onError: (error) {
          if (!subscriptionCancelled) {
            subscriptionCancelled = true;
            tempSub?.cancel();
          }
        },
        onDone: () {
          if (!subscriptionCancelled) {
            subscriptionCancelled = true;
            tempSub?.cancel();
          }
        },
        cancelOnError: true,
      );
      
      tempParser.parse(datagram.data);
      
      Future.delayed(Duration(milliseconds: 100), () {
        if (!subscriptionCancelled) {
          subscriptionCancelled = true;
          tempSub?.cancel();
        }
      });
      
    } catch (e) {}
  }

  void _addDiscoveredDrone({
    required int systemId,
    required int componentId,
    required String address,
    required int port,
    required Heartbeat heartbeat,
  }) {
    var droneKey = address;
    var now = DateTime.now();
    
    if (_discoveredDrones.containsKey(droneKey)) {
      var existing = _discoveredDrones[droneKey]!;
      if (systemId < existing.systemId) {
        _discoveredDrones[droneKey] = DiscoveredDrone(
          systemId: systemId,
          componentId: componentId,
          address: address,
          port: port,
          vehicleType: _getVehicleType(heartbeat.type),
          autopilot: _getAutopilotType(heartbeat.autopilot),
          lastSeenTime: now,
        );
      } else {
        existing._updateLastSeen();
      }
    } else {
      var drone = DiscoveredDrone(
        systemId: systemId,
        componentId: componentId,
        address: address,
        port: port,
        vehicleType: _getVehicleType(heartbeat.type),
        autopilot: _getAutopilotType(heartbeat.autopilot),
        lastSeenTime: now,
      );
      
      _discoveredDrones[droneKey] = drone;
      if (!_statusController.isClosed) {
        _statusController.add('Discovered: System $systemId at $address:$port');
      }
    }
    
    if (!_discoveredDronesController.isClosed) {
      _discoveredDronesController.add(_discoveredDrones.values.toList());
    }
  }

  void _cleanupOldDrones() {
    var now = DateTime.now();
    var keysToRemove = <String>[];
    
    for (var entry in _discoveredDrones.entries) {
      if (now.difference(entry.value.lastSeenTime).inSeconds > 60) {
        keysToRemove.add(entry.key);
      }
    }
    
    for (var key in keysToRemove) {
      _discoveredDrones.remove(key);
    }
    
    if (keysToRemove.isNotEmpty && !_discoveredDronesController.isClosed) {
      _discoveredDronesController.add(_discoveredDrones.values.toList());
    }
  }

  String _getVehicleType(int type) {
    const types = {
      1: 'Fixed Wing',
      2: 'Quadrotor',
      3: 'Coaxial',
      4: 'Helicopter',
      5: 'Antenna Tracker',
      6: 'GCS',
      10: 'Ground Rover',
      13: 'Hexarotor',
      14: 'Octorotor',
      15: 'Tricopter',
    };
    return types[type] ?? 'Unknown ($type)';
  }

  String _getAutopilotType(int autopilot) {
    const autopilots = {
      3: 'ArduPilot',
      12: 'PX4',
      0: 'Generic',
    };
    return autopilots[autopilot] ?? 'Unknown';
  }

  Future<void> connectToDrone(DiscoveredDrone drone) async {
    if (_isConnected) return;
    
    _host = drone.address;
    _port = drone.port;
    _targetSystem = drone.systemId;
    _targetComponent = drone.componentId;
    
    await _stopDiscovery();
    await connect();
  }

  Future<void> connect() async {
    try {
      _socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0, reuseAddress: false);
      
      _socket!.listen(
        _handleSocketEvent,
        onError: (error) {
          if (!_statusController.isClosed) {
            _statusController.add('Connection error: $error');
          }
          disconnect();
        },
        onDone: () {
          if (_isConnected) disconnect();
        },
        cancelOnError: false,
      );
      
      _isConnected = true;
      _wasConnectedViaHeartbeat = false;
      
      if (!_connectionController.isClosed) {
        _connectionController.add(true);
      }
      if (!_statusController.isClosed) {
        _statusController.add('Connected to $_host:$_port');
      }
      
      _startHeartbeat();
      
    } catch (e) {
      if (!_statusController.isClosed) {
        _statusController.add('Connection failed: $e');
      }
      if (!_connectionController.isClosed) {
        _connectionController.add(false);
      }
      await startDiscovery();
    }
  }

  void disconnect() {
    if (_isConnected) {
      _socket?.close();
      _socket = null;
      _isConnected = false;
      _wasConnectedViaHeartbeat = false;
      _isDownloading = false;
      
      _heartbeatTimer?.cancel();
      _heartbeatTimer = null;
      _missionTimeoutTimer?.cancel();
      _missionTimeoutTimer = null;
      _missionRequestRetryTimer?.cancel();
      _missionRequestRetryTimer = null;
      
      if (!_connectionController.isClosed) {
        _connectionController.add(false);
      }
      if (!_statusController.isClosed) {
        _statusController.add('Disconnected');
      }
    }
    
    _waypoints.clear();
    if (!_waypointsController.isClosed) {
      _waypointsController.add([]);
    }
    _expectedMissionCount = 0;
    _sequenceCounter = 0;
    
    _discoveredDrones.clear();
    _processedHeartbeats.clear();
    if (!_discoveredDronesController.isClosed) {
      _discoveredDronesController.add([]);
    }
    
    Future.delayed(Duration(milliseconds: 500), () {
      if (!_isConnected && !_isDisposed) {
        startDiscovery();
      }
    });
  }

  Future<void> _stopDiscovery() async {
    if (!_isDiscovering) return;
    _isDiscovering = false;
    _discoveryCleanupTimer?.cancel();
    _discoveryCleanupTimer = null;
    await Future.delayed(Duration(milliseconds: 1000));
  }

  void _handleSocketEvent(RawSocketEvent event) {
    if (event == RawSocketEvent.read) {
      Datagram? datagram = _socket?.receive();
      if (datagram != null) {
        _parser.parse(datagram.data);
      }
    }
  }

  void _handleMavlinkMessage(MavlinkFrame frame) {
    if (_isConnected && frame.systemId != _targetSystem) return;
    
    switch (frame.message.runtimeType) {
      case Heartbeat:
        _handleHeartbeat(frame.message as Heartbeat);
        break;
      case MissionCount:
        if (_isDownloading) {
          _handleMissionCount(frame.message as MissionCount);
        }
        break;
      case MissionItemInt:
        if (_isDownloading) {
          _handleMissionItem(frame.message as MissionItemInt);
        }
        break;
      case MissionAck:
        if (_isDownloading) {
          _handleMissionAck(frame.message as MissionAck);
        }
        break;
    }
  }

  void _handleHeartbeat(Heartbeat heartbeat) {
    if (!_wasConnectedViaHeartbeat && _isConnected) {
      _wasConnectedViaHeartbeat = true;
      if (!_statusController.isClosed) {
        _statusController.add('Vehicle heartbeat confirmed');
      }
    }
  }

  void _handleMissionCount(MissionCount missionCount) {
    _missionRequestRetryTimer?.cancel();
    _missionRequestRetryTimer = null;
    
    if (missionCount.count > 1000) {
      if (!_statusController.isClosed) {
        _statusController.add('ERROR: Mission count too large');
      }
      _isDownloading = false;
      return;
    }
    
    _expectedMissionCount = missionCount.count;
    _waypoints.clear();
    
    if (!_statusController.isClosed) {
      _statusController.add('Mission has ${missionCount.count} waypoints');
    }
    
    _missionTimeoutTimer?.cancel();
    _missionTimeoutTimer = Timer(Duration(seconds: 30), () {
      if (_isDownloading) {
        if (!_statusController.isClosed) {
          _statusController.add('Mission download timeout');
        }
        _isDownloading = false;
      }
    });
    
    for (int i = 0; i < missionCount.count; i++) {
      Timer(Duration(milliseconds: i * 100), () {
        if (_isDownloading) {
          _requestMissionItem(i);
        }
      });
    }
  }

  void _handleMissionItem(MissionItemInt missionItem) {
    bool alreadyExists = _waypoints.any((wp) => wp.sequence == missionItem.seq);
    if (alreadyExists) return;
    
    var waypoint = MissionWaypoint(
      sequence: missionItem.seq,
      command: missionItem.command,
      latitude: missionItem.x / 1e7,
      longitude: missionItem.y / 1e7,
      altitude: missionItem.z,
      param1: missionItem.param1,
      param2: missionItem.param2,
      param3: missionItem.param3,
      param4: missionItem.param4,
      frame: missionItem.frame,
      current: missionItem.current == 1,
      autocontinue: missionItem.autocontinue == 1,
    );
    
    _waypoints.add(waypoint);
    if (!_statusController.isClosed) {
      _statusController.add('Downloaded waypoint ${_waypoints.length}/${_expectedMissionCount}');
    }
    
    _waypoints.sort((a, b) => a.sequence.compareTo(b.sequence));
    if (!_waypointsController.isClosed) {
      _waypointsController.add(List.from(_waypoints));
    }
    
    if (_waypoints.length >= _expectedMissionCount) {
      _isDownloading = false;
      _missionTimeoutTimer?.cancel();
      _missionTimeoutTimer = null;
      
      if (!_statusController.isClosed) {
        _statusController.add('Mission download complete: ${_waypoints.length} waypoints');
      }
    }
  }

  void _handleMissionAck(MissionAck missionAck) {
    if (missionAck.type != 0) {
      if (!_statusController.isClosed) {
        _statusController.add('Mission error: ${missionAck.type}');
      }
      _isDownloading = false;
      _missionTimeoutTimer?.cancel();
      _missionTimeoutTimer = null;
      _missionRequestRetryTimer?.cancel();
      _missionRequestRetryTimer = null;
    }
  }

  Future<void> requestMission() async {
    if (!_isConnected || _isDownloading) return;
    
    _isDownloading = true;
    _waypoints.clear();
    _expectedMissionCount = 0;
    
    if (!_waypointsController.isClosed) {
      _waypointsController.add([]);
    }
    if (!_statusController.isClosed) {
      _statusController.add('Requesting mission list...');
    }
    
    var missionRequestList = MissionRequestList(
      targetSystem: _targetSystem,
      targetComponent: _targetComponent,
      missionType: mavMissionTypeMission,
    );
    
    _sendMessage(missionRequestList);
    
    _missionRequestRetryTimer?.cancel();
    _missionRequestRetryTimer = Timer(Duration(seconds: 3), () {
      if (_isDownloading && _expectedMissionCount == 0) {
        if (!_statusController.isClosed) {
          _statusController.add('Retrying mission request...');
        }
        _sendMessage(missionRequestList);
      }
    });
    
    _missionTimeoutTimer?.cancel();
    _missionTimeoutTimer = Timer(Duration(seconds: 15), () {
      if (_isDownloading) {
        _isDownloading = false;
        if (!_statusController.isClosed) {
          _statusController.add('Mission request timed out');
        }
        _missionTimeoutTimer = null;
        _missionRequestRetryTimer?.cancel();
      }
    });
  }

  void _requestMissionItem(int sequence) {
    var missionRequest = MissionRequestInt(
      targetSystem: _targetSystem,
      targetComponent: _targetComponent,
      seq: sequence,
      missionType: mavMissionTypeMission,
    );
    
    _sendMessage(missionRequest);
  }

  void _sendMessage(MavlinkMessage message) {
    final socket = _socket;
    if (!_isConnected || socket == null) return;
    
    try {
      var frame = MavlinkFrame.v2(_sequenceCounter, _systemId, _componentId, message);
      _sequenceCounter = (_sequenceCounter + 1) % 256;
      
      var serializedFrame = frame.serialize();
      socket.send(serializedFrame, InternetAddress(_host), _port);
    } catch (e) {
      if (!_statusController.isClosed) {
        _statusController.add('Message send failed: $e');
      }
    }
  }

  void _startHeartbeat() {
    _heartbeatTimer?.cancel();
    
    _heartbeatTimer = Timer.periodic(Duration(seconds: 1), (timer) {
      if (!_isConnected) {
        timer.cancel();
        _heartbeatTimer = null;
        return;
      }
      
      var heartbeat = Heartbeat(
        customMode: 0,
        type: mavTypeGcs,
        autopilot: mavAutopilotInvalid,
        baseMode: 0,
        systemStatus: mavStateActive,
        mavlinkVersion: MavlinkDialectCommon.mavlinkVersion,
      );
      
      _sendMessage(heartbeat);
    });
  }

  Future<void> dispose() async {
    if (_isDisposed) return;
    _isDisposed = true;
    
    await _parserSubscription?.cancel();
    _parserSubscription = null;
    
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
    _missionTimeoutTimer?.cancel();
    _missionTimeoutTimer = null;
    _missionRequestRetryTimer?.cancel();
    _missionRequestRetryTimer = null;
    _discoveryCleanupTimer?.cancel();
    _discoveryCleanupTimer = null;
    _heartbeatDeduplicationTimer?.cancel();
    _heartbeatDeduplicationTimer = null;
    
    disconnect();
    await _stopDiscovery();
    
    await _waypointsController.close();
    await _statusController.close();
    await _connectionController.close();
    await _discoveredDronesController.close();
  }
}

class DiscoveredDrone {
  final int systemId;
  final int componentId;
  final String address;
  final int port;
  final String vehicleType;
  final String autopilot;
  DateTime lastSeenTime;

  DiscoveredDrone({
    required this.systemId,
    required this.componentId,
    required this.address,
    required this.port,
    required this.vehicleType,
    required this.autopilot,
    required this.lastSeenTime,
  });

  String get lastSeen {
    var now = DateTime.now();
    var diff = now.difference(lastSeenTime);
    
    if (diff.inSeconds < 60) {
      return '${diff.inSeconds}s ago';
    } else if (diff.inMinutes < 60) {
      return '${diff.inMinutes}m ago';
    } else {
      return '${diff.inHours}h ago';
    }
  }

  void _updateLastSeen() {
    lastSeenTime = DateTime.now();
  }
}

class MissionWaypoint {
  final int sequence;
  final int command;
  final double latitude;
  final double longitude;
  final double altitude;
  final double param1;
  final double param2;
  final double param3;
  final double param4;
  final int frame;
  final bool current;
  final bool autocontinue;

  MissionWaypoint({
    required this.sequence,
    required this.command,
    required this.latitude,
    required this.longitude,
    required this.altitude,
    required this.param1,
    required this.param2,
    required this.param3,
    required this.param4,
    required this.frame,
    required this.current,
    required this.autocontinue,
  });

  String get commandName {
    if (sequence == 0) return 'HOME';
    
    const commands = {
      16: 'NAV_WAYPOINT',
      20: 'NAV_RTL',
      21: 'NAV_LAND', 
      22: 'NAV_TAKEOFF',
      18: 'NAV_LOITER_UNLIM',
      19: 'NAV_LOITER_TURNS',
      17: 'NAV_LOITER_TIME',
    };
    return commands[command] ?? 'CMD_$command';
  }
}