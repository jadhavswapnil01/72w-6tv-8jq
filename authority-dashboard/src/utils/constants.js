// Default: backend is reverse-proxied under /api on the same origin as the dashboard
// (vite.config.js proxy -> localhost:8000), so one ngrok domain serves both.
export const API_BASE_URL = import.meta.env.VITE_API_BASE_URL || '/api';
export const WS_BASE_URL = import.meta.env.VITE_WS_BASE_URL ||
  `${window.location.protocol === 'https:' ? 'wss' : 'ws'}://${window.location.host}/api`;
export const GOOGLE_MAPS_API_KEY = import.meta.env.VITE_GOOGLE_MAPS_API_KEY;

export const ALERT_TYPES = {
  SOS: 'Emergency SOS',
  GEO: 'Geofence Violation',
  ANOMALY: 'Behavior Anomaly',
  LOW_BATTERY: 'Low Battery',
  OFFLINE: 'Device Offline',
  FALL_DETECTED: 'Fall Detected',
  DEVIATION: 'Route Deviation',
  INACTIVITY: 'Inactivity Detected'
};

export const ALERT_SEVERITY = {
  CRITICAL: 'CRITICAL',
  HIGH: 'HIGH',
  MEDIUM: 'MEDIUM',
  LOW: 'LOW'
};

export const ALERT_STATUS = {
  ACTIVE: 'Active',
  ACKNOWLEDGED: 'Acknowledged',
  RESOLVED: 'Resolved',
  FALSE_POSITIVE: 'False Positive',
  AWAITING_RESPONSE: 'Awaiting Response'
};

export const ENTITY_TYPES = {
  POLICE: 'Police Station',
  HOSPITAL: 'Hospital',
  HOTEL: 'Hotel',
  TAXI_OPERATOR: 'Taxi Service'
};

export const VERIFICATION_TIERS = {
  GOLD: { color: '#FFD700', label: 'Gold' },
  SILVER: { color: '#C0C0C0', label: 'Silver' },
  BRONZE: { color: '#CD7F32', label: 'Bronze' }
};

export const MAP_STYLES = {
  default: [],
  dark: [
    { elementType: "geometry", stylers: [{ color: "#242f3e" }] },
    { elementType: "labels.text.stroke", stylers: [{ color: "#242f3e" }] },
    { elementType: "labels.text.fill", stylers: [{ color: "#746855" }] },
    {
      featureType: "administrative.locality",
      elementType: "labels.text.fill",
      stylers: [{ color: "#d59563" }],
    },
    {
      featureType: "poi",
      elementType: "labels.text.fill",
      stylers: [{ color: "#d59563" }],
    },
    {
      featureType: "poi.park",
      elementType: "geometry",
      stylers: [{ color: "#263c3f" }],
    },
    {
      featureType: "poi.park",
      elementType: "labels.text.fill",
      stylers: [{ color: "#6b9a76" }],
    },
    {
      featureType: "road",
      elementType: "geometry",
      stylers: [{ color: "#38414e" }],
    },
    {
      featureType: "road",
      elementType: "geometry.stroke",
      stylers: [{ color: "#212a37" }],
    },
    {
      featureType: "road",
      elementType: "labels.text.fill",
      stylers: [{ color: "#9ca5b3" }],
    },
    {
      featureType: "road.highway",
      elementType: "geometry",
      stylers: [{ color: "#746855" }],
    },
    {
      featureType: "road.highway",
      elementType: "geometry.stroke",
      stylers: [{ color: "#1f2835" }],
    },
    {
      featureType: "road.highway",
      elementType: "labels.text.fill",
      stylers: [{ color: "#f3d19c" }],
    },
    {
      featureType: "transit",
      elementType: "geometry",
      stylers: [{ color: "#2f3948" }],
    },
    {
      featureType: "transit.station",
      elementType: "labels.text.fill",
      stylers: [{ color: "#d59563" }],
    },
    {
      featureType: "water",
      elementType: "geometry",
      stylers: [{ color: "#17263c" }],
    },
    {
      featureType: "water",
      elementType: "labels.text.fill",
      stylers: [{ color: "#515c6d" }],
    },
    {
      featureType: "water",
      elementType: "labels.text.stroke",
      stylers: [{ color: "#17263c" }],
    },
  ]
};


export const DEFAULT_CENTER = { lat: 30.7333, lng: 76.7794 }; // Chandigarh
export const DEFAULT_ZOOM = 12;

