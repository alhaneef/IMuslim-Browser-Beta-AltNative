// Qibla direction — pure Dart mirror of the BirrBrowserEngine BIntl qibla
// great-circle bearing to the Kaaba at Makkah (21.4225 N, 39.8262 E).
// Bismillah Ar-Rahman Ar-Raheem.
//
//   theta = atan2( sin(dLon), cos(lat) * tan(kaabaLat) - sin(lat) * cos(dLon) )
//   normalized to [0, 360) degrees from true north.
//
// Verified against the engine (bun) and an independent python implementation;
// the measured Lagos value (63.32961134253236 degrees true north — the real
// great-circle bearing; the 57-58 estimate in the original task brief is not
// correct for these coordinates, see docs/VERIFICATION.md) is enforced in
// test/engine_test.dart.
import 'dart:math' as math;

const double kaabaLat = 21.4225;
const double kaabaLon = 39.8262;

/// Initial great-circle bearing in degrees from true north (0-360) toward
/// the Kaaba. Throws ArgumentError for out-of-range coordinates.
double qiblaBearing(double lat, double lon) {
  if (lat.isNaN || lat < -90 || lat > 90) {
    throw ArgumentError.value(lat, 'lat', 'outside [-90, 90]');
  }
  if (lon.isNaN || lon < -180 || lon > 180) {
    throw ArgumentError.value(lon, 'lon', 'outside [-180, 180]');
  }
  final double deg = math.pi / 180.0;
  final double phi1 = lat * deg;
  final double phi2 = kaabaLat * deg;
  final double dLon = (kaabaLon - lon) * deg;
  final double y = math.sin(dLon);
  final double x = math.cos(phi1) * math.tan(phi2) - math.sin(phi1) * math.cos(dLon);
  final double bearing = math.atan2(y, x) / deg;
  return normalize360(bearing);
}

/// Bearing to follow on a magnetic compass: true bearing minus magnetic
/// declination (declination east positive).
double qiblaBearingMagnetic(double lat, double lon, double declinationDeg) {
  if (declinationDeg.isNaN) {
    throw ArgumentError.value(declinationDeg, 'declinationDeg', 'must be finite');
  }
  return normalize360(qiblaBearing(lat, lon) - declinationDeg);
}

double normalize360(double deg) => ((deg % 360) + 360) % 360;
