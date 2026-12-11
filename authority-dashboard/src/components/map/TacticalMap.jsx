import { useState, useEffect, useCallback, useRef } from 'react';
import { useNavigate } from 'react-router-dom';
import { useLocation } from 'react-router-dom';
import { GoogleMap, useJsApiLoader, Marker, Polygon, Polyline, Circle, InfoWindow } from '@react-google-maps/api';
import { GOOGLE_MAPS_API_KEY, DEFAULT_CENTER, DEFAULT_ZOOM } from '../../utils/constants';
import { useMapStore } from '../../store/mapStore';
import { useAlertsStore } from '../../store/alertsStore';
import { MapControls } from './MapControls';
import { AddMapItemModal } from './AddMapItemModal';
import { useQuery } from '@tanstack/react-query';
import { analyticsAPI } from '../../api/analytics';
import { touristsAPI } from '../../api/tourists';
import axios from '../../api/axios';
import { ChevronDown, Map as MapIcon, Database, Plus, MapPin } from 'lucide-react';
import { useThemeStore } from '../../store/themeStore';
import { authorityAlertsAPI } from '../../api/authorityAlerts';
import { geofencingAPI } from '../../api/geofencing';
import * as THREE from 'three';
import { X, Search } from 'lucide-react'; // Add Search, X to imports
const GOOGLE_MAPS_LIBRARIES = ['places', 'geometry', 'visualization', 'webgl'];

// Replace with your Google Cloud "Vector" Map ID. 
const MAP_ID = "80bd485b37b608011c1cb4b3";

const containerStyle = {
  width: '100%',
  height: '100%',
  borderRadius: '1.5rem',
};

// --- Custom Sathi Map Styles ---

const SATHI_DARK_MAP_STYLE = [
  { elementType: "geometry", stylers: [{ color: "#242f3e" }] },
  { elementType: "labels.text.stroke", stylers: [{ color: "#242f3e" }] },
  { elementType: "labels.text.fill", stylers: [{ color: "#746855" }] },
  { featureType: "administrative.locality", elementType: "labels.text.fill", stylers: [{ color: "#d59563" }] },
  { featureType: "poi", elementType: "labels.text.fill", stylers: [{ color: "#d59563" }] },
  { featureType: "poi.park", elementType: "geometry", stylers: [{ color: "#263c3f" }] },
  { featureType: "poi.park", elementType: "labels.text.fill", stylers: [{ color: "#6b9a76" }] },
  { featureType: "road", elementType: "geometry", stylers: [{ color: "#38414e" }] },
  { featureType: "road", elementType: "geometry.stroke", stylers: [{ color: "#212a37" }] },
  { featureType: "road", elementType: "labels.text.fill", stylers: [{ color: "#9ca5b3" }] },
  { featureType: "road.highway", elementType: "geometry", stylers: [{ color: "#746855" }] },
  { featureType: "road.highway", elementType: "geometry.stroke", stylers: [{ color: "#1f2835" }] },
  { featureType: "road.highway", elementType: "labels.text.fill", stylers: [{ color: "#f3d19c" }] },
  { featureType: "water", elementType: "geometry", stylers: [{ color: "#17263c" }] },
  { featureType: "water", elementType: "labels.text.fill", stylers: [{ color: "#515c6d" }] },
  { featureType: "water", elementType: "labels.text.stroke", stylers: [{ color: "#17263c" }] }
];

const SATHI_LIGHT_MAP_STYLE = [
  { elementType: "geometry", stylers: [{ color: "#f5f5f5" }] },
  { elementType: "labels.icon", stylers: [{ visibility: "off" }] },
  { elementType: "labels.text.fill", stylers: [{ color: "#616161" }] },
  { elementType: "labels.text.stroke", stylers: [{ color: "#f5f5f5" }] },
  { featureType: "poi.park", elementType: "geometry", stylers: [{ color: "#e5f5e0" }] },
  { featureType: "water", elementType: "geometry", stylers: [{ color: "#c9e9f6" }] }
];

const createFloatingMarker = (color, scale = 1.8) => ({
  path: "M12 2C8.13 2 5 5.13 5 9c0 5.25 7 13 7 13s7-7.75 7-13c0-3.87-3.13-7-7-7zm0 9.5c-1.38 0-2.5-1.12-2.5-2.5s1.12-2.5 2.5-2.5 2.5 1.12 2.5 2.5-1.12 2.5-2.5 2.5z",
  fillColor: color,
  fillOpacity: 1,
  strokeColor: "#ffffff",
  strokeWeight: 2,
  scale: scale,
  anchor: { x: 12, y: 22 },
  labelOrigin: { x: 12, y: -10 }
});

const AlertUserDetails = ({ alert }) => {
  const touristId = alert.tourist_id;
  const { data: statusData, isLoading: statusLoading } = useQuery({
    queryKey: ['tourist-status', touristId],
    queryFn: () => touristsAPI.getTouristStatus(touristId),
    enabled: !!touristId,
    staleTime: 60000
  });

  const sseConnected = sessionStorage.getItem('sse_connected') === 'true';

  useQuery({
    queryKey: ['authority-alerts'],
    queryFn: () => authorityAlertsAPI.getActiveAlerts({ limit: 100 }),
    enabled: !sseConnected,     // 👈 stop when SSE is live
    refetchInterval: sseConnected ? false : 30000,
  });


  // Fetch profile photo
  const { data: photoBlob, isLoading: photoLoading } = useQuery({
    queryKey: ['tourist-photo', touristId],
    queryFn: () => touristsAPI.getProfilePhoto(touristId),
    enabled: !!touristId,
    staleTime: 300000,
  });

  const [imageUrl, setImageUrl] = useState(null);

  useEffect(() => {
    if (photoBlob) {
      const url = URL.createObjectURL(photoBlob);
      setImageUrl(url);
      return () => URL.revokeObjectURL(url);
    } else if (statusData?.profile_photo_cid) {
      // Fallback to IPFS URL if blob isn't available but CID is
      setImageUrl(`https://ipfs.io/ipfs/${statusData.profile_photo_cid}`);
    }
  }, [photoBlob, statusData]);

  const displayId = touristId || 'Unknown ID';
  const displayName = statusData?.exists ? "Identity Protected" : "Unknown User";
  const displayStatus = statusData?.valid ? "Active Token" : "Invalid/Expired";

  return (
    <div className="mt-3 pt-3 border-t border-gray-100 dark:border-slate-700">
      <div className="flex items-start gap-3">
        <div className="w-12 h-12 rounded-full bg-gray-100 dark:bg-slate-700 overflow-hidden flex-shrink-0 border border-gray-200 dark:border-slate-600 flex items-center justify-center">
          {imageUrl ? (
            <img src={imageUrl} alt="User" className="w-full h-full object-cover" />
          ) : (
            <span className="text-lg font-bold text-teal-600 dark:text-teal-400">
              {displayName.charAt(0)}
            </span>
          )}
        </div>
        <div className="flex-1 space-y-2">
          <div><h4 className="text-sm font-bold text-gray-900 dark:text-white leading-tight">{displayName}</h4><p className="text-[10px] text-gray-500 dark:text-slate-400 font-mono mt-0.5">ID: {displayId}</p></div>
          <div className="flex items-center gap-2 text-xs">
            <span className="text-gray-600 dark:text-slate-400">Status:</span>
            <span className={`font-bold px-1.5 py-0.5 rounded ${statusData?.valid ? 'bg-green-50 dark:bg-green-900/30 text-green-700 dark:text-green-400' : 'bg-red-50 dark:bg-red-900/30 text-red-700 dark:text-red-400'}`}>{statusLoading ? 'Checking...' : displayStatus}</span>
          </div>
        </div>
      </div>
    </div>
  );
};

export const TacticalMap = () => {
  const navigate = useNavigate();
  const [isLegendOpen, setIsLegendOpen] = useState(false);
  const [clickLocation, setClickLocation] = useState(null);
  const [showAddModal, setShowAddModal] = useState(false);
  const [isAddMode, setIsAddMode] = useState(false);
  const [map, setMap] = useState(null);
  const [selectedMarker, setSelectedMarker] = useState(null);
  const overlayRef = useRef(null);
  const isDarkMode = useThemeStore((state) => state.isDarkMode);
  const [userLocation, setUserLocation] = useState(null);
  const [isLocationEditMode, setIsLocationEditMode] = useState(false);

  const { isLoaded } = useJsApiLoader({
    id: 'google-map-script',
    googleMapsApiKey: GOOGLE_MAPS_API_KEY,
    version: "beta",
    libraries: GOOGLE_MAPS_LIBRARIES,
    preventGoogleFontsLoading: true, // Performance optimization
  });

  const [geofences, setGeofences] = useState([]);
  const [entities, setEntities] = useState([]);
  const [showSearchBar, setShowSearchBar] = useState(false);
  const searchBarInputRef = useRef(null);
  const [searchAutocomplete, setSearchAutocomplete] = useState(null);

  const addGeofence = useCallback((geofence) => {
  setGeofences((prev) => {
    if (prev.some(g => g.id === geofence.id)) return prev;
    return [geofence, ...prev];
  });
}, []);


  // Store hooks
  const { center, zoom, layers, tracking } = useMapStore();
  const alerts = useAlertsStore((state) => state.alerts);
  const selectAlert = useAlertsStore((state) => state.selectAlert);
  const selectedAlertId = useAlertsStore(state => state.selectedAlertId); // Track selected ID

  useEffect(() => {
    if (map && center.lat && center.lng) {
      map.panTo(center);
      map.setZoom(18);
      
      const matchingAlert = alerts.find(a =>
        Math.abs(parseFloat(a.location_lat) - center.lat) < 0.0001 &&
        Math.abs(parseFloat(a.location_lon) - center.lng) < 0.0001
      );

      if (matchingAlert) {
        setSelectedMarker({ ...matchingAlert, markerType: 'alert' });
      }
    }
  }, [map, center, alerts]);

  useEffect(() => {
  const handler = (e) => {
    const geofence = e.detail;
    console.log('[Map] Adding geofence from SSE:', geofence);
    setGeofences((prev) => {
      if (prev.some(g => g.id === geofence.id)) return prev;
      return [geofence, ...prev];
    });
  };

  window.addEventListener('geofence-created', handler);
  return () => window.removeEventListener('geofence-created', handler);
}, []);

  // NEW: Geofence focusing from SSE
  useEffect(() => {
    if (location.state?.focusGeofence && location.state?.fromSSE && map) {
      const geofenceId = location.state.focusGeofence;
      const lat = location.state.lat;
      const lng = location.state.lng;
      
      if (lat && lng) {
        // Ensure geofences layer is enabled
        const { layers, toggleLayer } = useMapStore.getState();
        if (!layers.geofences) {
          toggleLayer('geofences');
        }
        
        // Pan and zoom to geofence
        setTimeout(() => {
          map.panTo({ lat, lng });
          map.setZoom(17); // Zoom level appropriate for geofences
          
          console.log('[TacticalMap] Focused on geofence from SSE:', geofenceId);
          
          // Optional: Find and highlight the geofence
          const matchingGeofence = geofences.find(g => g.id === geofenceId);
          if (matchingGeofence) {
            setSelectedMarker({ ...matchingGeofence, markerType: 'geofence' });
          }
        }, 200);
        
        // Clear state to prevent re-focusing
        window.history.replaceState({}, document.title);
      }
    }
  }, [map, location.state, geofences]);

  useEffect(() => {
    if (navigator.geolocation) {
      navigator.geolocation.getCurrentPosition(
        (position) => {
          const { latitude, longitude } = position.coords;
          setUserLocation({ lat: latitude, lng: longitude });
        },
        (error) => console.warn("Geolocation permission denied:", error)
      );
    }
  }, []);
const hasFetchedGeofencesRef = useRef(false);

  // PATCH: Fetch geofences based on user's current city
  useEffect(() => {
    const fetchLocalGeofences = async () => {
      if (!layers.geofences || !userLocation || !window.google) return;

      try {
        const geocoder = new window.google.maps.Geocoder();
        const response = await geocoder.geocode({ location: userLocation });

        if (response.results[0]) {
          const cityComp = response.results[0].address_components.find(
            c => c.types.includes('locality') || c.types.includes('administrative_area_level_2')
          );

          if (cityComp) {
            // Fetch for detected city + hardcoded fallbacks if needed
            const citiesToFetch = [cityComp.long_name, 'Pune', 'Mumbai'].join(',');
            const res = await geofencingAPI.getGeofencesByCities(citiesToFetch);
            setGeofences(Array.isArray(res) ? res : res.geofences || []);
          }
        }
      } catch (error) {
        console.error("Failed to load local geofences:", error);
      }
    };
      if (
    !layers.geofences ||
    !userLocation ||
    !isLoaded ||
    hasFetchedGeofencesRef.current
  ) return;
    hasFetchedGeofencesRef.current = true;
    fetchLocalGeofences();
  }, [layers.geofences, userLocation, isLoaded]); // Check isLoaded to ensure Google API exists

  // PATCH: Initialize Google Places search bar correctly when input renders
  useEffect(() => {
    // Only run if map API is loaded, input exists, and we are in search mode
    if (!window.google || !window.google.maps || !window.google.maps.places || !showSearchBar || !searchBarInputRef.current) return;

    try {
      // Clear previous instance if any
      if (searchAutocomplete) {
        window.google.maps.event.clearInstanceListeners(searchAutocomplete);
      }

      const autocomplete = new window.google.maps.places.Autocomplete(searchBarInputRef.current, {
        fields: ["geometry", "formatted_address", "name"], // Optimize fields
        types: ['establishment', 'geocode'],
        componentRestrictions: { country: 'in' } // Restrict to India
      });

      autocomplete.addListener('place_changed', () => {
        const place = autocomplete.getPlace();

        if (!place.geometry || !place.geometry.location) {
          alert('No details available for this place');
          return;
        }

        const lat = place.geometry.location.lat();
        const lng = place.geometry.location.lng();

        // Pan and zoom to selected place
        if (map) {
          map.panTo({ lat, lng });
          map.setZoom(17);
          
          // Optional: Add a temporary marker or highlight
          new window.google.maps.Marker({
            position: { lat, lng },
            map: map,
            title: place.name,
            animation: window.google.maps.Animation.DROP
          });
        }

        setShowSearchBar(false);
      });

      setSearchAutocomplete(autocomplete);
    } catch (e) {
      console.error("Error initializing autocomplete:", e);
    }
  }, [map, showSearchBar, isLoaded]); // Dependency on showSearchBar ensures it runs when input appears

  const { data: heatmapData } = useQuery({
    queryKey: ['heatmap-data'],
    queryFn: analyticsAPI.getHeatmapData,
    enabled: layers.heatmap,
    refetchInterval: 60000,
    retry: false,
    onError: (err) => console.warn("Heatmap fetch failed:", err)
  });

  const activeAlerts = alerts.filter(a => a.status === 'ACTIVE');

  // --- THREE.JS OVERLAY ---
  useEffect(() => {
    if (!map || !window.google || !window.google.maps || !window.google.maps.WebGLOverlayView) return;

    if (activeAlerts.length === 0) {
      if (overlayRef.current) {
        overlayRef.current.setMap(null);
        overlayRef.current = null;
      }
      return;
    }

    const createOverlay = (alertsData) => {
      class ThreeOverlay extends window.google.maps.WebGLOverlayView {
        constructor(alerts) {
          super();
          this.alerts = alerts;
          this.meshes = [];
        }
        onAdd() {
          this.scene = new THREE.Scene();
          this.camera = new THREE.PerspectiveCamera();
          const ambientLight = new THREE.AmbientLight(0xffffff, 0.75);
          this.scene.add(ambientLight);
          const directionalLight = new THREE.DirectionalLight(0xffffff, 0.5);
          directionalLight.position.set(0, 1, 0);
          this.scene.add(directionalLight);

          this.alerts.forEach(alert => {
            if (!alert.location_lat || !alert.location_lon) return;
            const geometry = new THREE.CylinderGeometry(5, 5, 80, 8);
            const color = alert.severity === 'CRITICAL' ? 0xff0000 : 0xffa500;
            const material = new THREE.MeshLambertMaterial({
              color: color,
              transparent: true,
              opacity: 0.6,
              emissive: color,
              emissiveIntensity: 0.5
            });
            const mesh = new THREE.Mesh(geometry, material);
            mesh.userData = { lat: alert.location_lat, lng: alert.location_lon };
            this.scene.add(mesh);
            this.meshes.push(mesh);
          });
        }
        onContextRestored({ gl }) {
          this.renderer = new THREE.WebGLRenderer({ canvas: gl.canvas, context: gl, ...gl.getContextAttributes() });
          this.renderer.autoClear = false;
        }
        onDraw({ gl, transformer }) {
          const latLngAltitudeLiteral = { lat: this.alerts[0]?.location_lat || 0, lng: this.alerts[0]?.location_lon || 0, altitude: 100 };
          const matrix = transformer.fromLatLngAltitude(latLngAltitudeLiteral);
          this.camera.projectionMatrix = new THREE.Matrix4().fromArray(matrix);
          this.meshes.forEach(mesh => {
            const point = transformer.fromLatLngAltitude({ lat: mesh.userData.lat, lng: mesh.userData.lng, altitude: 40 });
            mesh.position.set(point[0], point[1], point[2]);
            mesh.rotation.y += 0.02;
            mesh.position.y += Math.sin(Date.now() * 0.005) * 0.5;
          });
          this.renderer.render(this.scene, this.camera);
          this.requestRedraw();
        }
      }
      return new ThreeOverlay(alertsData);
    };

    if (overlayRef.current) overlayRef.current.setMap(null);
    const overlay = createOverlay(activeAlerts);
    overlay.setMap(map);
    overlayRef.current = overlay;

    return () => { if (overlayRef.current) { overlayRef.current.setMap(null); overlayRef.current = null; } };
  }, [map, activeAlerts]);

  const handleMarkerClick = (item, type) => { setSelectedMarker({ ...item, markerType: type }); if (type === 'alert') selectAlert(item); };

  const handleMapClick = (e) => {
    if (isAddMode) {
      setClickLocation({ lat: e.latLng.lat(), lng: e.latLng.lng() });
      setShowAddModal(true);
      setIsAddMode(false);
    } else if (isLocationEditMode) {
      // When in location edit mode, update the clicked location
      setClickLocation({ lat: e.latLng.lat(), lng: e.latLng.lng() });
      setIsLocationEditMode(false);
      setShowAddModal(true); // Re-show modal with new location
    } else {
      setSelectedMarker(null);
    }
  };

  const handleMapRightClick = (e) => {
    const lat = e.latLng.lat();
    const lng = e.latLng.lng();
    setClickLocation({ lat, lng });
    setShowAddModal(true);
  };

  const handleLocationEdit = () => {
    setIsLocationEditMode(true);
    setShowAddModal(false); // Hide modal temporarily
  };

  const handleAccessData = (alert) => {
    navigate('/access', { state: { dtid: alert.tourist_id, reason: `Emergency Response: ${alert.title} - ${alert.description}` } });
  };

  const getGeofenceColor = (riskLevel) => {
    const colors = { 'LOW': '#10b981', 'MEDIUM': '#f59e0b', 'HIGH': '#f97316', 'CRITICAL': '#ef4444', 'RESTRICTED': '#dc2626' };
    return colors[riskLevel] || '#9ca3af';
  };

  const getEntityIcon = (type) => {
    const icons = { 'POLICE': createFloatingMarker('#3b82f6'), 'HOSPITAL': createFloatingMarker('#ef4444'), 'HOTEL': createFloatingMarker('#8b5cf6'), 'RESCUE': createFloatingMarker('#f59e0b'), 'GUIDE': createFloatingMarker('#10b981') };
    return icons[type] || createFloatingMarker('#6b7280');
  };

  const onLoad = useCallback((mapInstance) => {
    setMap(mapInstance);
    mapInstance.setTilt(67.5);
    mapInstance.setHeading(45);
  }, []);

  if (!isLoaded) return <div className="w-full h-full flex items-center justify-center bg-gray-50 dark:bg-slate-900"><div className="animate-spin rounded-full h-12 w-12 border-b-2 border-teal-600"></div></div>;

  return (
    <div className="relative w-full h-full rounded-3xl overflow-hidden shadow-card border border-gray-200 dark:border-slate-700 bg-white dark:bg-slate-800 transition-all duration-300">
      {/* ADD MODE GUIDANCE BANNER */}
      {isAddMode && (
        <div className="absolute top-6 left-1/2 transform -translate-x-1/2 z-[60] shadow-xl">
          <div className="bg-slate-900/90 backdrop-blur-md text-white px-6 py-3 rounded-full border border-teal-500/50 flex items-center gap-3 shadow-2xl shadow-teal-900/20">
            <MapPin className="w-5 h-5 animate-pulse" />
            <span className="font-bold text-sm">
              Click on the map to select the location for your alert or geofence
            </span>
            <button
              onClick={() => setIsAddMode(false)}
              className="ml-2 p-1 hover:bg-white/20 rounded-full transition-colors"
              aria-label="Cancel"
            >
              <X className="w-4 h-4" />
            </button>
          </div>
        </div>
      )}

      {/* LOCATION EDIT MODE GUIDANCE */}
      {isLocationEditMode && (
        <div className="absolute top-4 left-1/2 transform -translate-x-1/2 z-50 animate-bounce">
          <div className="bg-gradient-to-r from-blue-600 to-indigo-600 text-white px-6 py-3 rounded-full shadow-2xl border-2 border-white dark:border-slate-700 flex items-center gap-3">
            <MapPin className="w-5 h-5 animate-pulse" />
            <span className="font-bold text-sm">
              Click on the map to update the location, or use the search bar
            </span>
            <button
              onClick={() => {
                setIsLocationEditMode(false);
                setShowAddModal(true);
              }}
              className="ml-2 p-1 hover:bg-white/20 rounded-full transition-colors"
              aria-label="Cancel"
            >
              <X className="w-4 h-4" />
            </button>
          </div>
        </div>
      )}

      {/* Google Places Search Bar */}
      {showSearchBar && (
        <div className="absolute top-20 left-4 right-4 z-20 md:left-auto md:right-4 md:w-96">
          <div className="bg-white dark:bg-slate-800 rounded-xl shadow-xl border border-gray-200 dark:border-slate-700 p-3">
            <div className="flex items-center gap-2">
              <Search className="w-5 h-5 text-gray-400 dark:text-slate-500" />
              <input
                ref={searchBarInputRef}
                type="text"
                placeholder="Search for a location..."
                className="flex-1 px-4 py-2 bg-gray-50 dark:bg-slate-900 border border-gray-200 dark:border-slate-700 rounded-lg text-sm text-gray-900 dark:text-white focus:outline-none focus:ring-2 focus:ring-teal-500"
              />
              <button
                onClick={() => setShowSearchBar(false)}
                className="p-2 hover:bg-gray-100 dark:hover:bg-slate-700 rounded-lg text-gray-500 dark:text-slate-400"
              >
                <X className="w-4 h-4" />
              </button>
            </div>
          </div>
        </div>
      )}

      <GoogleMap
        key={isDarkMode ? 'dark-map' : 'light-map'}
        mapContainerStyle={containerStyle}
        center={userLocation || center}
        zoom={zoom}
        onLoad={onLoad}
        onClick={handleMapClick}
        onRightClick={handleMapRightClick}
        options={{
          mapId: MAP_ID,
          styles: null,
          disableDefaultUI: true,
          zoomControl: true,
          mapTypeControl: false,
          streetViewControl: false,
          fullscreenControl: true,
          tilt: 67.5,
          heading: 45,
          rotateControl: true,
          gestureHandling: 'greedy',
          draggableCursor: isAddMode || isLocationEditMode ? 'crosshair' : 'grab',
          zoomControlOptions: { position: window.google.maps.ControlPosition.RIGHT_CENTER }
        }}
      >
        {/* PATCH: Updated Geofence Rendering to match Backend API */}
        {layers.geofences && geofences.map(g => {
          // Safe extraction of coordinates
          const lat = parseFloat(g.lat);
          const lng = parseFloat(g.lng);

          // Skip invalid coordinates
          if (isNaN(lat) || isNaN(lng)) return null;

          const color = getGeofenceColor(g.risk_level);

          // Render as Circle based on Backend Data
          return (
            <Circle
              key={g.id}
              center={{ lat, lng }}
              radius={g.radius || 100}
              options={{
                fillColor: color,
                fillOpacity: 0.2,
                strokeColor: color,
                strokeWeight: 2,
                clickable: true
              }}
              onClick={() => handleMarkerClick(g, 'geofence')}
            />
          );
        })}

        {layers.activeSOS && activeAlerts.map(a => (<Marker key={a.alert_id} position={{ lat: parseFloat(a.location_lat), lng: parseFloat(a.location_lon) }} icon={{ path: "M12 2C8.13 2 5 5.13 5 9c0 5.25 7 13 7 13s7-7.75 7-13c0-3.87-3.13-7-7-7zm0 9.5c-1.38 0-2.5-1.12-2.5-2.5s1.12-2.5 2.5-2.5 2.5 1.12 2.5 2.5-1.12 2.5-2.5 2.5z", fillColor: a.severity === 'CRITICAL' ? '#ef4444' : '#f59e0b', fillOpacity: 1, strokeColor: "#ffffff", strokeWeight: 2, scale: 2.2, anchor: { x: 12, y: 22 } }} animation={window.google.maps.Animation.BOUNCE} onClick={() => handleMarkerClick(a, 'alert')} zIndex={1000} />))}

        {layers.entities && entities.map(e => (<Marker key={e.entity_id} position={{ lat: parseFloat(e.latitude), lng: parseFloat(e.longitude) }} icon={getEntityIcon(e.type)} onClick={() => handleMarkerClick(e, 'entity')} />))}

        {layers.breadcrumbs && Array.from(tracking.locations.entries()).map(([sessionId, locations]) => (<Polyline key={sessionId} path={locations.map(loc => ({ lat: loc.lat, lng: loc.lon }))} options={{ strokeColor: '#0d9488', strokeOpacity: 0.8, strokeWeight: 5, geodesic: true }} />))}

        {layers.heatmap && heatmapData?.heatmap && window.google && (<window.google.maps.visualization.HeatmapLayer data={heatmapData.heatmap.map(p => ({ location: new window.google.maps.LatLng(p.lat, p.lng), weight: p.weight }))} options={{ radius: 40, opacity: 0.7, gradient: ['rgba(0, 255, 255, 0)', 'rgba(0, 255, 255, 1)', 'rgba(0, 191, 255, 1)', 'rgba(0, 0, 127, 1)', 'rgba(63, 0, 91, 1)', 'rgba(127, 0, 63, 1)', 'rgba(191, 0, 31, 1)', 'rgba(255, 0, 0, 1)'] }} />)}

        {selectedMarker && (
          <InfoWindow
            position={{ lat: parseFloat(selectedMarker.location_lat || selectedMarker.latitude || selectedMarker.geometry?.center?.lat), lng: parseFloat(selectedMarker.location_lon || selectedMarker.longitude || selectedMarker.geometry?.center?.lon) }}
            onCloseClick={() => setSelectedMarker(null)}
            options={{ pixelOffset: new window.google.maps.Size(0, -30) }}
          >
            <div className="bg-white dark:bg-slate-800 p-1 min-w-[250px] max-w-sm rounded-lg">
              {selectedMarker.markerType === 'alert' && (
                <>
                  <div className="flex items-center gap-2 mb-2 pb-2 border-b border-gray-100 dark:border-slate-700">
                    <span className="text-xl">🚨</span>
                    <div><h3 className="font-bold text-gray-900 dark:text-white text-sm">{selectedMarker.title}</h3><span className={`text-[10px] font-bold px-1.5 py-0.5 rounded ${selectedMarker.severity === 'CRITICAL' ? 'text-red-600 dark:text-red-400 bg-red-50 dark:bg-red-900/20' : 'text-amber-600 dark:text-amber-400 bg-amber-50 dark:bg-amber-900/20'}`}>{selectedMarker.severity}</span></div>
                  </div>
                  <p className="text-xs text-gray-600 dark:text-slate-300 mb-2">{selectedMarker.description}</p>
                  <AlertUserDetails alert={selectedMarker} />
                  <div className="mt-3"><button onClick={() => handleAccessData(selectedMarker)} className="w-full py-1.5 bg-red-600 hover:bg-red-700 text-white text-xs font-bold rounded-lg flex items-center justify-center gap-2"><Database className="w-3 h-3" /> Access Data</button></div>
                </>
              )}
              {selectedMarker.markerType === 'geofence' && (
                <>
                  <h3 className="font-bold text-gray-900 dark:text-white mb-1">{selectedMarker.name}</h3>
                  <p className="text-xs text-gray-600 dark:text-slate-300 mb-1">{selectedMarker.description}</p>
                  <span className={`text-[10px] px-2 py-0.5 rounded font-semibold`} style={{ backgroundColor: getGeofenceColor(selectedMarker.risk_level) + '20', color: getGeofenceColor(selectedMarker.risk_level) }}>{selectedMarker.risk_level} Risk</span>
                </>
              )}
              {selectedMarker.markerType === 'entity' && (
                <>
                  <h3 className="font-bold text-gray-900 dark:text-white mb-1 text-sm">{selectedMarker.name}</h3>
                  <p className="text-xs text-gray-500 dark:text-slate-400 uppercase tracking-wide mb-2 font-semibold">{selectedMarker.type}</p>
                  <div className="flex items-center justify-between bg-gray-50 dark:bg-slate-700/50 p-2 rounded-lg mb-2">
                    <div className="flex items-center gap-1"><span className="text-amber-400 text-xs">★</span><span className="text-xs font-bold text-gray-800 dark:text-slate-200">{selectedMarker.average_rating?.toFixed(1) || 'N/A'}</span></div>
                    <span className="text-[10px] text-gray-400 dark:text-slate-500">({selectedMarker.total_ratings} reviews)</span>
                  </div>
                  {selectedMarker.verification_status === 'VERIFIED' && <div className="flex items-center gap-1.5 text-teal-700 dark:text-teal-400 bg-teal-50 dark:bg-teal-900/30 px-2 py-1 rounded border border-teal-100 dark:border-teal-800 w-full justify-center"><span className="text-xs">✓</span><span className="text-[10px] font-bold tracking-wide">VERIFIED PARTNER</span></div>}
                </>
              )}
            </div>
          </InfoWindow>
        )}
      </GoogleMap>

      <MapControls />

      <div className="absolute top-4 right-10 z-10 flex gap-2">
        {/* Search Button */}
        <button
          onClick={() => setShowSearchBar(!showSearchBar)}
          className={`w-10 h-10 rounded-xl shadow-lg border border-gray-100 dark:border-slate-700 transition-all flex items-center justify-center ${showSearchBar ? 'bg-teal-600 text-white' : 'bg-white dark:bg-slate-800 text-gray-700 dark:text-slate-200 hover:bg-gray-50 dark:hover:bg-slate-700'}`}
          title="Search location"
        >
          <Search className="w-5 h-5" />
        </button>

        {/* Add button */}
        <button
          onClick={() => setIsAddMode(!isAddMode)}
          className={`w-10 h-10 rounded-xl shadow-lg border border-gray-100 dark:border-slate-700 transition-all flex items-center justify-center ${isAddMode ? 'bg-teal-600 text-white' : 'bg-white dark:bg-slate-800 text-gray-700 dark:text-slate-200 hover:bg-gray-50 dark:hover:bg-slate-700'}`}
          title={isAddMode ? 'Cancel add mode' : 'Add alert or geofence'}
        >
          <Plus className="w-5 h-5" />
        </button>

        {/* Legend button (existing) */}
        <div className="relative">
          <button onClick={() => setIsLegendOpen(!isLegendOpen)} className="flex items-center gap-2 px-4 py-2.5 bg-white dark:bg-slate-800 rounded-xl shadow-lg border border-gray-100 dark:border-slate-700 text-sm font-semibold text-gray-700 dark:text-slate-200 hover:bg-gray-50 dark:hover:bg-slate-700 transition-all">
            <MapIcon className="w-4 h-4 text-teal-600 dark:text-teal-400" /> Legend <ChevronDown className="w-4 h-4" />
          </button>
          {isLegendOpen && (
            <div className="absolute top-full right-0 mt-2 w-56 bg-white dark:bg-slate-800 rounded-xl shadow-xl border border-gray-100 dark:border-slate-700 overflow-hidden p-2 z-20">
              <div className="space-y-1">
                {[{ label: 'Critical Alert', color: 'bg-red-500' }, { label: 'Warning / Risk', color: 'bg-amber-500' }, { label: 'Police Unit', color: 'bg-blue-500' }, { label: 'Medical / Hospital', color: 'bg-red-400' }, { label: 'Verified Guide', color: 'bg-teal-500' }, { label: 'Safe Zone', color: 'border-2 border-emerald-500 bg-emerald-50 dark:bg-emerald-900/20' }, { label: 'High Density (Heatmap)', gradient: true }].map((item, i) => (
                  <div key={i} className="flex items-center gap-3 p-2 hover:bg-gray-50 dark:hover:bg-slate-700 rounded-lg">
                    {item.gradient ? <div className="w-3 h-3 rounded-full bg-gradient-to-r from-red-500 to-yellow-400" /> : <div className={`w-3 h-3 rounded-full shadow-sm ${item.color}`} />}
                    <span className="text-xs font-medium text-gray-600 dark:text-slate-300">{item.label}</span>
                  </div>
                ))}
              </div>
            </div>
          )}
        </div>
      </div>

      {showAddModal && clickLocation && !isLocationEditMode && (
        <AddMapItemModal
          location={clickLocation}
          onClose={() => setShowAddModal(false)}
          onLocationEdit={handleLocationEdit}
        />
      )}
    </div>
  );
};