#!/usr/bin/env python3
"""
USA Base Map Tile Generator (RESUMABLE)
Generates zoom 5-10 tiles for offline use - can resume after interruption

Requirements:
  pip install pillow requests

Usage:
  python generate_usa_tiles.py
  
Features:
  - Automatically skips existing tiles
  - Retries failed downloads
  - Can resume after interruption
  - Progress tracking
"""

import os
import math
import requests
from PIL import Image
from io import BytesIO
import time
import json
from datetime import datetime

# USA bounds
USA_MIN_LAT = 24.396308
USA_MAX_LAT = 49.384358
USA_MIN_LON = -125.0
USA_MAX_LON = -66.93457

# Configuration
ZOOM_LEVELS = [5, 6, 7, 8, 9, 10]
OUTPUT_DIR = "assets/maptiles"
TILE_SOURCES = {
    'hybrid': 'https://mt1.google.com/vt/lyrs=y&x={x}&y={y}&z={z}',
    'satellite': 'https://mt1.google.com/vt/lyrs=s&x={x}&y={y}&z={z}',
}
SELECTED_SOURCE = 'hybrid'  # Change to 'satellite' if preferred

# Network settings
REQUEST_TIMEOUT = 15  # seconds
MAX_RETRIES = 3
RETRY_DELAY = 2  # seconds between retries
RATE_LIMIT_DELAY = 0.1  # seconds between requests

def lon_to_tile_x(lon, zoom):
    """Convert longitude to tile X coordinate"""
    return int((lon + 180.0) / 360.0 * (1 << zoom))

def lat_to_tile_y(lat, zoom):
    """Convert latitude to tile Y coordinate"""
    lat_rad = math.radians(lat)
    return int((1.0 - math.log(math.tan(lat_rad) + (1 / math.cos(lat_rad))) / math.pi) / 2.0 * (1 << zoom))

def is_tile_in_usa(x, y, zoom):
    """Check if tile intersects with USA bounds"""
    n = 1 << zoom
    
    # Convert tile to lat/lon bounds
    lon_min = (x / n) * 360.0 - 180.0
    lon_max = ((x + 1) / n) * 360.0 - 180.0
    
    lat_rad = math.atan(math.sinh(math.pi * (1 - 2 * y / n)))
    lat_min = math.degrees(lat_rad)
    lat_rad_max = math.atan(math.sinh(math.pi * (1 - 2 * (y + 1) / n)))
    lat_max = math.degrees(lat_rad_max)
    
    # Check overlap
    return not (lon_max < USA_MIN_LON or lon_min > USA_MAX_LON or 
                lat_max < USA_MIN_LAT or lat_min > USA_MAX_LAT)

def tile_exists(x, y, zoom, output_dir):
    """Check if tile file already exists"""
    tile_path = os.path.join(output_dir, str(zoom), str(x), f"{y}.png")
    return os.path.exists(tile_path) and os.path.getsize(tile_path) > 0

def download_tile_with_retry(x, y, zoom, source_url, max_retries=MAX_RETRIES):
    """Download a single tile with retry logic"""
    url = source_url.format(x=x, y=y, z=zoom)
    
    for attempt in range(max_retries):
        try:
            response = requests.get(url, timeout=REQUEST_TIMEOUT, headers={
                'User-Agent': 'Mozilla/5.0 (Mission Waypoint Reader)'
            })
            
            if response.status_code == 200:
                img = Image.open(BytesIO(response.content))
                return img
            elif response.status_code == 404:
                # Tile doesn't exist on server
                return None
            else:
                print(f"  Attempt {attempt + 1}/{max_retries}: Status {response.status_code} for {x},{y}")
                if attempt < max_retries - 1:
                    time.sleep(RETRY_DELAY)
                    
        except requests.exceptions.Timeout:
            print(f"  Attempt {attempt + 1}/{max_retries}: Timeout for {x},{y}")
            if attempt < max_retries - 1:
                time.sleep(RETRY_DELAY * 2)  # Longer delay for timeouts
                
        except requests.exceptions.RequestException as e:
            print(f"  Attempt {attempt + 1}/{max_retries}: Network error for {x},{y}: {str(e)[:50]}")
            if attempt < max_retries - 1:
                time.sleep(RETRY_DELAY * 2)
                
        except Exception as e:
            print(f"  Attempt {attempt + 1}/{max_retries}: Error for {x},{y}: {e}")
            if attempt < max_retries - 1:
                time.sleep(RETRY_DELAY)
    
    return False  # Failed after all retries

def save_progress(zoom, stats, output_dir):
    """Save progress to resume later"""
    progress_file = os.path.join(output_dir, 'download_progress.json')
    progress_data = {
        'last_zoom': zoom,
        'timestamp': datetime.now().isoformat(),
        'stats': stats
    }
    try:
        with open(progress_file, 'w') as f:
            json.dump(progress_data, f, indent=2)
    except Exception as e:
        print(f"Warning: Could not save progress: {e}")

def load_progress(output_dir):
    """Load previous progress"""
    progress_file = os.path.join(output_dir, 'download_progress.json')
    if os.path.exists(progress_file):
        try:
            with open(progress_file, 'r') as f:
                return json.load(f)
        except:
            return None
    return None

def generate_tiles():
    """Generate all tiles for USA at specified zoom levels"""
    
    # Create output directory
    os.makedirs(OUTPUT_DIR, exist_ok=True)
    
    # Load previous progress
    previous_progress = load_progress(OUTPUT_DIR)
    if previous_progress:
        print(f"📂 Found previous session from {previous_progress['timestamp']}")
        print(f"   Last completed zoom: {previous_progress.get('last_zoom', 'Unknown')}")
        print(f"   Resuming download...\n")
    
    source_url = TILE_SOURCES[SELECTED_SOURCE]
    stats = {
        'total_tiles': 0,
        'downloaded': 0,
        'skipped': 0,
        'failed': 0,
        'zoom_stats': {}
    }
    
    print(f"🗺️  USA Base Map Tile Generator (RESUMABLE)")
    print(f"📍 Bounds: {USA_MIN_LAT}° to {USA_MAX_LAT}° N, {USA_MIN_LON}° to {USA_MAX_LON}° W")
    print(f"🔍 Zoom levels: {ZOOM_LEVELS}")
    print(f"🎨 Source: {SELECTED_SOURCE}")
    print(f"💾 Output: {OUTPUT_DIR}")
    print(f"🔄 Mode: Skip existing tiles, download missing only")
    print()
    
    start_time = time.time()
    
    for zoom in ZOOM_LEVELS:
        zoom_start_time = time.time()
        print(f"\n{'='*60}")
        print(f"Processing Zoom Level {zoom}")
        print(f"{'='*60}")
        
        # Calculate tile bounds for this zoom level
        min_x = lon_to_tile_x(USA_MIN_LON, zoom)
        max_x = lon_to_tile_x(USA_MAX_LON, zoom)
        min_y = lat_to_tile_y(USA_MAX_LAT, zoom)
        max_y = lat_to_tile_y(USA_MIN_LAT, zoom)
        
        total_tiles_this_zoom = (max_x - min_x + 1) * (max_y - min_y + 1)
        tiles_in_usa = 0
        downloaded_this_zoom = 0
        skipped_this_zoom = 0
        failed_this_zoom = 0
        
        print(f"Tile range: X[{min_x}-{max_x}], Y[{min_y}-{max_y}]")
        print(f"Max possible tiles: {total_tiles_this_zoom}")
        
        # Create zoom directory
        zoom_dir = os.path.join(OUTPUT_DIR, str(zoom))
        os.makedirs(zoom_dir, exist_ok=True)
        
        for x in range(min_x, max_x + 1):
            # Create X directory
            x_dir = os.path.join(zoom_dir, str(x))
            os.makedirs(x_dir, exist_ok=True)
            
            column_downloaded = 0
            column_skipped = 0
            column_failed = 0
            
            for y in range(min_y, max_y + 1):
                stats['total_tiles'] += 1
                
                # Skip tiles outside USA
                if not is_tile_in_usa(x, y, zoom):
                    stats['skipped'] += 1
                    skipped_this_zoom += 1
                    continue
                
                tiles_in_usa += 1
                tile_path = os.path.join(x_dir, f"{y}.png")
                
                # Skip if already exists
                if tile_exists(x, y, zoom, OUTPUT_DIR):
                    stats['skipped'] += 1
                    skipped_this_zoom += 1
                    column_skipped += 1
                    continue
                
                # Download tile
                img = download_tile_with_retry(x, y, zoom, source_url)
                
                if img and img is not None and img is not False:
                    try:
                        img.save(tile_path, 'PNG', optimize=True)
                        stats['downloaded'] += 1
                        downloaded_this_zoom += 1
                        column_downloaded += 1
                        print(f"  ✓ Downloaded: {x},{y}")
                    except Exception as e:
                        stats['failed'] += 1
                        failed_this_zoom += 1
                        column_failed += 1
                        print(f"  ✗ Save failed: {x},{y} - {e}")
                elif img is None:
                    # Tile doesn't exist on server (404)
                    stats['skipped'] += 1
                    skipped_this_zoom += 1
                else:
                    stats['failed'] += 1
                    failed_this_zoom += 1
                    column_failed += 1
                    print(f"  ✗ Failed: {x},{y}")
                
                # Rate limiting
                time.sleep(RATE_LIMIT_DELAY)
            
            # Progress update per X column
            progress = ((x - min_x + 1) / (max_x - min_x + 1)) * 100
            if column_downloaded > 0 or column_failed > 0:
                print(f"  Column {x}: +{column_downloaded} downloaded, {column_skipped} skipped, {column_failed} failed | Progress: {progress:.1f}%")
            
            # Save progress periodically (every column)
            if (x - min_x) % 10 == 0:
                save_progress(zoom, stats, OUTPUT_DIR)
        
        stats['zoom_stats'][zoom] = {
            'tiles_in_usa': tiles_in_usa,
            'downloaded': downloaded_this_zoom,
            'skipped': skipped_this_zoom,
            'failed': failed_this_zoom,
            'time_seconds': int(time.time() - zoom_start_time)
        }
        
        zoom_elapsed = time.time() - zoom_start_time
        print(f"\n✓ Zoom {zoom} complete ({int(zoom_elapsed)}s):")
        print(f"  - Tiles in USA bounds: {tiles_in_usa}")
        print(f"  - Downloaded: {downloaded_this_zoom}")
        print(f"  - Skipped (existing): {skipped_this_zoom}")
        print(f"  - Failed: {failed_this_zoom}")
        
        # Save progress after each zoom level
        save_progress(zoom, stats, OUTPUT_DIR)
    
    # Save metadata
    metadata = {
        'source': SELECTED_SOURCE,
        'zoom_levels': ZOOM_LEVELS,
        'bounds': {
            'min_lat': USA_MIN_LAT,
            'max_lat': USA_MAX_LAT,
            'min_lon': USA_MIN_LON,
            'max_lon': USA_MAX_LON,
        },
        'stats': stats,
        'generated_at': datetime.now().isoformat(),
        'total_time_seconds': int(time.time() - start_time)
    }
    
    with open(os.path.join(OUTPUT_DIR, 'metadata.json'), 'w') as f:
        json.dump(metadata, f, indent=2)
    
    # Final summary
    total_elapsed = time.time() - start_time
    print(f"\n{'='*60}")
    print(f"🎉 Generation Complete!")
    print(f"{'='*60}")
    print(f"Total time: {int(total_elapsed / 60)}m {int(total_elapsed % 60)}s")
    print(f"Total tiles processed: {stats['total_tiles']}")
    print(f"Downloaded (new): {stats['downloaded']}")
    print(f"Skipped (existing): {stats['skipped']}")
    print(f"Failed: {stats['failed']}")
    print(f"\nTiles saved to: {OUTPUT_DIR}")
    print(f"Estimated size: ~{stats['downloaded'] * 15 // 1024} MB")
    
    if stats['failed'] > 0:
        print(f"\n⚠️  {stats['failed']} tiles failed to download")
        print(f"💡 Tip: Run this script again to retry failed tiles")
        print(f"    All existing tiles will be skipped automatically")
    
    print()
    print("Next steps:")
    print("1. Copy 'assets/maptiles' folder to your Flutter project")
    print("2. Add to pubspec.yaml assets section:")
    print("   assets:")
    print("     - assets/maptiles/")
    print("3. Run 'flutter pub get'")
    print("4. Use HybridOfflineTileProvider in your app")
    
    # Clean up progress file on successful completion
    if stats['failed'] == 0:
        progress_file = os.path.join(OUTPUT_DIR, 'download_progress.json')
        if os.path.exists(progress_file):
            os.remove(progress_file)
    
    return stats

if __name__ == '__main__':
    print("🚀 Starting USA Base Map Tile Generation...\n")
    
    # Check if resuming
    previous = load_progress(OUTPUT_DIR)
    if previous:
        print(f"⚠️  Detected incomplete previous download")
        print(f"   This will SKIP all existing tiles and download only missing ones\n")
    
    # Estimate tiles
    estimated_tiles = sum([
        (lon_to_tile_x(USA_MAX_LON, z) - lon_to_tile_x(USA_MIN_LON, z) + 1) *
        (lat_to_tile_y(USA_MIN_LAT, z) - lat_to_tile_y(USA_MAX_LAT, z) + 1)
        for z in ZOOM_LEVELS
    ])
    
    print(f"ℹ️  Estimated tiles to check: ~{estimated_tiles}")
    print(f"⚠️  Network timeout: {REQUEST_TIMEOUT}s, Retries: {MAX_RETRIES}")
    print(f"⏱️  Estimated time: 1-3 hours (depending on connection and existing tiles)")
    print(f"🌐 Source: {SELECTED_SOURCE}")
    print()
    print(f"💡 TIP: If download is interrupted, just run this script again!")
    print(f"         It will automatically skip existing tiles.\n")
    
    response = input("Continue? (yes/no): ")
    if response.lower() not in ['yes', 'y']:
        print("Cancelled.")
        exit(0)
    
    print()
    try:
        stats = generate_tiles()
        
        # Exit code based on failures
        if stats['failed'] > 0:
            print(f"\n⚠️  Exiting with failures. Run again to retry.")
            exit(1)
        else:
            print(f"\n✅ All tiles downloaded successfully!")
            exit(0)
            
    except KeyboardInterrupt:
        print("\n\n⚠️  Download interrupted by user")
        print("💡 Progress saved! Run this script again to resume from where you left off.")
        exit(130)
    except Exception as e:
        print(f"\n\n❌ Fatal error: {e}")
        print("💡 Progress saved! Run this script again to resume.")
        exit(1)