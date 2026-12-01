const axios = require('axios');

/**
 * IP-based geolocation service.
 * Resolves client IP to country/city/district using a free public API.
 * Falls back to Rwanda (Kigali) when detection fails or IP is localhost/private.
 */
class LocationService {
  // Default fallback location (Rwanda)
  static DEFAULT_LOCATION = {
    country: 'Rwanda',
    city: 'Kigali',
    district: 'Kigali',
  };

  // Private/reserved IP ranges that won't geolocate
  static isPrivateIP(ip) {
    if (!ip) return true;
    // Strip IPv6 prefix for IPv4-mapped addresses
    const ipv4 = ip.replace(/^::ffff:/, '');
    return (
      ipv4.startsWith('10.') ||
      ipv4.startsWith('172.16.') ||
      ipv4.startsWith('192.168.') ||
      ipv4 === '127.0.0.1' ||
      ipv4 === 'localhost' ||
      ipv4.startsWith('::1') ||
      ipv4 === '::'
    );
  }

  /**
   * Get location from IP address.
   * Tries ipapi.co first, falls back to ipinfo.io, then defaults to Rwanda.
   */
  static async getLocationFromIP(ip) {
    if (!ip || LocationService.isPrivateIP(ip)) {
      return LocationService.DEFAULT_LOCATION;
    }

    // Try ipapi.co (free, no key required for basic)
    try {
      const response = await axios.get(`https://ipapi.co/${ip}/json/`, {
        timeout: 5000,
      });
      if (response.data && response.data.country_name) {
        return {
          country: response.data.country_name,
          city: response.data.city || response.data.country_name,
          district: response.data.region || response.data.city || response.data.country_name,
        };
      }
    } catch (e) {
      console.warn('ipapi.co lookup failed:', e.message);
    }

    // Try ipinfo.io fallback
    try {
      const response = await axios.get(`https://ipinfo.io/${ip}/json`, {
        timeout: 5000,
      });
      if (response.data && response.data.country) {
        return {
          country: response.data.country,
          city: response.data.city || response.data.country,
          district: response.data.region || response.data.city || response.data.country,
        };
      }
    } catch (e) {
      console.warn('ipinfo.io lookup failed:', e.message);
    }

    // Final fallback: Rwanda
    return LocationService.DEFAULT_LOCATION;
  }

  /**
   * Resolve location for a request context.
   * Priority: provided context fields -> IP geolocation -> default (Rwanda).
   */
  static async resolveLocation(context, reqIp) {
    // If context already has country/city/district, use them
    if (
      (context.country || context.city || context.district) &&
      context.country !== 'your country' &&
      context.country !== ''
    ) {
      return {
        country: context.country || 'Rwanda',
        city: context.city || 'Kigali',
        district: context.district || 'Kigali',
      };
    }

    // Try IP-based geolocation
    const ipLocation = await LocationService.getLocationFromIP(reqIp);
    return ipLocation;
  }
}

module.exports = LocationService;
