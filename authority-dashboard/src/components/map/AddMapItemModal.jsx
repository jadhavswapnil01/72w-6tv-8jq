import { useState, useEffect, useRef } from 'react';
import { X, AlertTriangle, Newspaper, MapPin, Zap, Search, Edit2, Check } from 'lucide-react';
import { motion, AnimatePresence } from 'framer-motion';
import { useMutation, useQueryClient } from '@tanstack/react-query';
import { alertsAPI } from '../../api/alerts';
import { authorityAlertsAPI } from '../../api/authorityAlerts';
import { geofencingAPI } from '../../api/geofencing';
import axios from '../../api/axios';
import { GOOGLE_MAPS_API_KEY } from '../../utils/constants';

export const AddMapItemModal = ({ location, onClose, onLocationEdit }) => {
  const [activeTab, setActiveTab] = useState('MANUAL');
  const [selectedPlace, setSelectedPlace] = useState(null);
  const [isEditingLocation, setIsEditingLocation] = useState(false);
  const [autoGenerateRadius, setAutoGenerateRadius] = useState(true);
  const autocompleteRef = useRef(null);
  const searchInputRef = useRef(null);

  const [formData, setFormData] = useState({
    title: '',
    description: '',
    city: '',
    severity: 'MEDIUM',
    alert_type: 'MANUAL',
    radius: 100,
    expires_hours: 24,
    news_text: '',
    news_city: '',
    source_url: '',
    geofence_title: '',
    geofence_description: '',
    risk_level: 'MEDIUM',
    geofence_radius: 100,
    unit_type: 'POLICE',
    unit_name: '',
    emergency_type: 'EARTHQUAKE',
    mass_radius: 1000
  });

  const queryClient = useQueryClient();

  // Initialize Google Places Autocomplete with proper error handling
  useEffect(() => {
    if (!window.google || !window.google.maps || !window.google.maps.places || !searchInputRef.current) {
      console.warn('Google Maps API not fully loaded yet');
      return;
    }

    try {
      const autocomplete = new window.google.maps.places.Autocomplete(searchInputRef.current, {
        types: ['establishment', 'geocode'],
        componentRestrictions: { country: 'in' }
      });

      autocomplete.addListener('place_changed', () => {
        const place = autocomplete.getPlace();
        
        if (!place.geometry) {
          alert('No details available for this place');
          return;
        }

        const lat = place.geometry.location.lat();
        const lng = place.geometry.location.lng();
        
        let city = '';
        if (place.address_components) {
          const cityComponent = place.address_components.find(
            comp => comp.types.includes('locality') || comp.types.includes('administrative_area_level_2')
          );
          city = cityComponent ? cityComponent.long_name : '';
        }

        setSelectedPlace({
          name: place.name || place.formatted_address,
          lat,
          lng,
          city: city.toLowerCase(),
          formatted_address: place.formatted_address
        });

        setFormData(prev => ({
          ...prev,
          city: city.toLowerCase(),
          news_city: city.toLowerCase()
        }));

        setIsEditingLocation(false);
      });

      autocompleteRef.current = autocomplete;
    } catch (error) {
      console.error('Failed to initialize Google Places Autocomplete:', error);
    }

    return () => {
      // Cleanup
      if (autocompleteRef.current) {
        window.google.maps.event.clearInstanceListeners(searchInputRef.current);
      }
    };
  }, []);

  // Set initial location from map click
  useEffect(() => {
    if (location && !selectedPlace) {
      if (window.google && window.google.maps) {
        const geocoder = new window.google.maps.Geocoder();
        geocoder.geocode({ location }, (results, status) => {
          if (status === 'OK' && results[0]) {
            const place = results[0];
            let city = '';
            
            const cityComponent = place.address_components?.find(
              comp => comp.types.includes('locality') || comp.types.includes('administrative_area_level_2')
            );
            city = cityComponent ? cityComponent.long_name : '';

            setSelectedPlace({
              name: place.formatted_address,
              lat: location.lat,
              lng: location.lng,
              city: city.toLowerCase(),
              formatted_address: place.formatted_address
            });

            setFormData(prev => ({
              ...prev,
              city: city.toLowerCase(),
              news_city: city.toLowerCase()
            }));
          }
        });
      }
    }
  }, [location, selectedPlace]);

  const addItemMutation = useMutation({
    mutationFn: async (data) => {
      const finalLocation = selectedPlace || location;
      
      if (!finalLocation) {
        throw new Error('Location is required');
      }

      if (activeTab === 'MANUAL') {
        return authorityAlertsAPI.createManualAlert({
          title: data.title,
          description: data.description,
          city: data.city.toLowerCase(),
          lat: finalLocation.lat,
          lng: finalLocation.lng,
          severity: data.severity,
          alert_type: data.alert_type,
          radius: data.radius,
          expires_hours: data.expires_hours
        });
      } else if (activeTab === 'NEWS') {
        return geofencingAPI.analyzeNews({
          news_text: data.news_text,
          city: data.news_city.toLowerCase(),
          category: 'news_alert',
          lat: finalLocation.lat,
          lng: finalLocation.lng
        });
      } else if (activeTab === 'GEOFENCE') {
        if (autoGenerateRadius) {
          return geofencingAPI.analyzeNews({
            news_text: data.geofence_title + (data.geofence_description ? ': ' + data.geofence_description : ''),
            city: data.city.toLowerCase(),
            category: 'manual_zone',
            lat: finalLocation.lat,  // <--- ADD THIS
            lng: finalLocation.lng   // <--- ADD THIS
          });
        } else {
          return geofencingAPI.createManualGeofence({
            title: data.geofence_title,
            description: data.geofence_description,
            lat: finalLocation.lat,
            lng: finalLocation.lng,
            radius: data.geofence_radius,
            risk_level: data.risk_level,
            city: data.city.toLowerCase(),
            category: 'manual',
            expires_hours: 24,
            reasoning: 'Manually created by authority'
          });
        }
      } else if (activeTab === 'UNIT') {
        return axios.post('/entities/register', {
          type: data.unit_type,
          name: data.unit_name,
          latitude: finalLocation.lat,
          longitude: finalLocation.lng,
          contact_info: { description: data.description }
        });
      } else if (activeTab === 'MASS_SOS') {
        return alertsAPI.broadcastEmergency({
          lat: finalLocation.lat,
          lng: finalLocation.lng,
          radius: data.mass_radius,
          type: data.emergency_type,
          message: data.description
        });
      }
    },
    onSuccess: (data, variables) => {
      queryClient.invalidateQueries(['active-alerts']);
      queryClient.invalidateQueries(['authority-alerts']);
      queryClient.invalidateQueries(['geofences']);
      queryClient.invalidateQueries(['nearby-entities']);
      
      if (activeTab === 'MASS_SOS') {
        alert(`Broadcast Sent! ${data.users_affected || 0} users affected.`);
      } else if (activeTab === 'NEWS') {
        alert(`AI Analysis Complete!\nSeverity: ${data.risk_level}\nRadius: ${data.radius}m\nReasoning: ${data.reasoning}`);
      } else if (activeTab === 'GEOFENCE' && autoGenerateRadius) {
        alert(`Risk Zone Created!\nSeverity: ${data.risk_level}\nAuto-calculated Radius: ${data.radius}m`);
      }
      onClose();
    },
    onError: (error) => {
      console.error("Failed to add item:", error);
      alert(`Failed: ${error.message || 'Unknown error'}`);
    }
  });

  const handleSubmit = (e) => {
    e.preventDefault();
    
    if (!selectedPlace && !location) {
      alert('Please select a location first');
      return;
    }

    if (activeTab === 'GEOFENCE' && !formData.geofence_title.trim()) {
      alert('Risk Zone title is required');
      return;
    }

    if (activeTab === 'MANUAL' && !formData.title.trim()) {
      alert('Alert title is required');
      return;
    }

    if (activeTab === 'NEWS' && !formData.news_text.trim()) {
      alert('News text is required');
      return;
    }

    addItemMutation.mutate(formData);
  };

  // Handle location edit - close modal and allow map selection
  const handleEditLocation = () => {
    setIsEditingLocation(true);
    if (onLocationEdit) {
      onLocationEdit(); // This will be called from TacticalMap to hide modal temporarily
    }
  };

  const tabs = [
    { key: 'MANUAL', label: '📍 Alert', icon: MapPin, desc: 'Create verified safety alert with full details' },
    { key: 'NEWS', label: '📰 News', icon: Newspaper, desc: 'Submit news for AI-powered severity analysis' },
    { key: 'GEOFENCE', label: '🛡️ Risk Zone', icon: null, desc: 'Define hazardous area with automatic or manual radius' },
    { key: 'UNIT', label: '🚓 Unit', icon: null, desc: 'Register emergency response unit on map' },
    { key: 'MASS_SOS', label: '🚨 Mass SOS', icon: AlertTriangle, desc: 'Broadcast critical emergency to all nearby tourists' }
  ];

  const currentTab = tabs.find(t => t.key === activeTab);

  return (
    <AnimatePresence>
      <div className="fixed inset-0 z-[60] flex items-center justify-center p-4 bg-black/60 backdrop-blur-sm">
        <motion.div
          initial={{ opacity: 0, scale: 0.95 }}
          animate={{ opacity: 1, scale: 1 }}
          exit={{ opacity: 0, scale: 0.95 }}
          className="bg-white dark:bg-slate-800 rounded-2xl w-full max-w-2xl shadow-2xl border border-gray-100 dark:border-slate-700 max-h-[85vh] overflow-hidden flex flex-col"
        >
          {/* Header - Fixed */}
          <div className="flex justify-between items-center p-6 pb-4 border-b border-gray-100 dark:border-slate-700">
            <div>
              <h3 className="text-xl font-bold text-gray-900 dark:text-white">Add to Map</h3>
              <p className="text-xs text-gray-500 dark:text-slate-400 mt-0.5">{currentTab?.desc}</p>
            </div>
            <button onClick={onClose} className="p-2 hover:bg-gray-100 dark:hover:bg-slate-700 rounded-lg text-gray-500 dark:text-slate-400">
              <X className="w-5 h-5" />
            </button>
          </div>

          {/* Scrollable Content */}
          <div className="flex-1 overflow-y-auto p-6 pt-4">
            {/* Location Display Bar */}
            {selectedPlace && !isEditingLocation && (
              <div className="mb-4 p-3 bg-blue-50 dark:bg-blue-900/20 rounded-xl border border-blue-100 dark:border-blue-900/30 flex items-center justify-between">
                <div className="flex items-center gap-2 flex-1 min-w-0">
                  <MapPin className="w-4 h-4 text-blue-600 dark:text-blue-400 flex-shrink-0" />
                  <div className="flex-1 min-w-0">
                    <p className="text-sm font-bold text-blue-900 dark:text-blue-200 truncate">{selectedPlace.name}</p>
                    <p className="text-xs text-blue-600 dark:text-blue-400 truncate">{selectedPlace.formatted_address}</p>
                  </div>
                </div>
                <button
                  type="button"
                  onClick={handleEditLocation}
                  className="ml-2 p-2 hover:bg-blue-100 dark:hover:bg-blue-900/40 rounded-lg text-blue-600 dark:text-blue-400 flex-shrink-0"
                  title="Edit location"
                >
                  <Edit2 className="w-4 h-4" />
                </button>
              </div>
            )}

            {/* Google Places Search (when editing) */}
            {isEditingLocation && (
              <div className="mb-4">
                <label className="block text-xs font-bold text-gray-500 dark:text-slate-400 uppercase mb-2">Search Location</label>
                <div className="relative">
                  <Search className="absolute left-3 top-3 w-5 h-5 text-gray-400 dark:text-slate-500" />
                  <input
                    ref={searchInputRef}
                    type="text"
                    className="w-full pl-10 pr-4 py-3 bg-white dark:bg-slate-900 border border-gray-200 dark:border-slate-700 rounded-xl text-gray-900 dark:text-white focus:outline-none focus:ring-2 focus:ring-teal-500"
                    placeholder="Search for a place..."
                  />
                </div>
                <p className="text-xs text-gray-500 dark:text-slate-400 mt-2">
                  Or click "Done" to select location directly on the map
                </p>
                <button
                  type="button"
                  onClick={() => setIsEditingLocation(false)}
                  className="mt-2 px-4 py-2 bg-teal-600 text-white rounded-lg text-sm font-semibold hover:bg-teal-700 transition-colors"
                >
                  <Check className="w-4 h-4 inline mr-1" /> Done
                </button>
              </div>
            )}

            {/* Tab Navigation */}
            <div className="flex gap-2 mb-6 overflow-x-auto pb-2">
              {tabs.map(tab => (
                <button
                  key={tab.key}
                  type="button"
                  onClick={() => setActiveTab(tab.key)}
                  className={`flex-1 min-w-[90px] py-2.5 px-3 rounded-lg text-xs font-bold transition-colors whitespace-nowrap ${
                    activeTab === tab.key 
                      ? tab.key === 'MASS_SOS' 
                        ? 'bg-red-600 text-white shadow-md' 
                        : 'bg-teal-600 text-white shadow-md'
                      : 'bg-gray-100 dark:bg-slate-700 text-gray-600 dark:text-slate-300 hover:bg-gray-200 dark:hover:bg-slate-600'
                  }`}
                >
                  {tab.label}
                </button>
              ))}
            </div>

            <form onSubmit={handleSubmit} className="space-y-4">
              
              {/* MANUAL ALERT TAB */}
              {activeTab === 'MANUAL' && (
                <>
                  <div className="bg-blue-50 dark:bg-blue-900/20 p-3 rounded-xl border border-blue-100 dark:border-blue-900/30 mb-4">
                    <div className="flex items-center gap-2 text-blue-700 dark:text-blue-400 text-xs font-bold mb-1">
                      <MapPin className="w-4 h-4" /> VERIFIED SAFETY ALERT
                    </div>
                    <ul className="text-[10px] text-blue-600 dark:text-blue-300 space-y-0.5 ml-6 list-disc">
                      <li>Create official alert with authority verification</li>
                      <li>Includes precise location, severity, and expiry time</li>
                      <li>Visible to all tourists in affected radius</li>
                    </ul>
                  </div>
                  
                  <div>
                    <label className="block text-xs font-bold text-gray-500 dark:text-slate-400 uppercase mb-1">Title *</label>
                    <input 
                      type="text" 
                      className="w-full px-4 py-3 bg-white dark:bg-slate-900 border border-gray-200 dark:border-slate-700 rounded-xl text-gray-900 dark:text-white focus:outline-none focus:ring-2 focus:ring-teal-500" 
                      placeholder="e.g., Road Accident on MG Road"
                      value={formData.title} 
                      onChange={e => setFormData({...formData, title: e.target.value})} 
                      required 
                    />
                  </div>

                  <div>
                    <label className="block text-xs font-bold text-gray-500 dark:text-slate-400 uppercase mb-1">City *</label>
                    <input 
                      type="text" 
                      className="w-full px-4 py-3 bg-white dark:bg-slate-900 border border-gray-200 dark:border-slate-700 rounded-xl text-gray-900 dark:text-white focus:outline-none focus:ring-2 focus:ring-teal-500" 
                      placeholder="e.g., pune"
                      value={formData.city} 
                      onChange={e => setFormData({...formData, city: e.target.value.toLowerCase()})} 
                      required 
                    />
                  </div>

                  <div className="grid grid-cols-2 gap-4">
                    <div>
                      <label className="block text-xs font-bold text-gray-500 dark:text-slate-400 uppercase mb-1">Severity</label>
                      <select 
                        className="w-full px-4 py-3 bg-white dark:bg-slate-900 border border-gray-200 dark:border-slate-700 rounded-xl text-gray-900 dark:text-white focus:outline-none focus:ring-2 focus:ring-teal-500" 
                        value={formData.severity} 
                        onChange={e => setFormData({...formData, severity: e.target.value})}
                      >
                        <option value="LOW">Low</option>
                        <option value="MEDIUM">Medium</option>
                        <option value="HIGH">High</option>
                        <option value="CRITICAL">Critical</option>
                      </select>
                    </div>
                    <div>
                      <label className="block text-xs font-bold text-gray-500 dark:text-slate-400 uppercase mb-1">Type</label>
                      <select 
                        className="w-full px-4 py-3 bg-white dark:bg-slate-900 border border-gray-200 dark:border-slate-700 rounded-xl text-gray-900 dark:text-white focus:outline-none focus:ring-2 focus:ring-teal-500" 
                        value={formData.alert_type} 
                        onChange={e => setFormData({...formData, alert_type: e.target.value})}
                      >
                        <option value="MANUAL">Manual</option>
                        <option value="INCIDENT">Incident</option>
                        <option value="WARNING">Warning</option>
                        <option value="ADVISORY">Advisory</option>
                      </select>
                    </div>
                  </div>

                  <div className="grid grid-cols-2 gap-4">
                    <div>
                      <label className="block text-xs font-bold text-gray-500 dark:text-slate-400 uppercase mb-1">Radius (m)</label>
                      <input 
                        type="number" 
                        className="w-full px-4 py-3 bg-white dark:bg-slate-900 border border-gray-200 dark:border-slate-700 rounded-xl text-gray-900 dark:text-white focus:outline-none focus:ring-2 focus:ring-teal-500" 
                        value={formData.radius} 
                        onChange={e => setFormData({...formData, radius: parseInt(e.target.value)})} 
                        min="50"
                        max="10000"
                      />
                    </div>
                    <div>
                      <label className="block text-xs font-bold text-gray-500 dark:text-slate-400 uppercase mb-1">Expires (hrs)</label>
                      <input 
                        type="number" 
                        className="w-full px-4 py-3 bg-white dark:bg-slate-900 border border-gray-200 dark:border-slate-700 rounded-xl text-gray-900 dark:text-white focus:outline-none focus:ring-2 focus:ring-teal-500" 
                        value={formData.expires_hours} 
                        onChange={e => setFormData({...formData, expires_hours: parseInt(e.target.value)})} 
                        min="1"
                        max="720"
                      />
                    </div>
                  </div>
                </>
              )}

              {/* NEWS TAB */}
              {activeTab === 'NEWS' && (
                <>
                  <div className="bg-amber-50 dark:bg-amber-900/20 p-3 rounded-xl border border-amber-100 dark:border-amber-900/30 mb-4">
                    <div className="flex items-center gap-2 text-amber-700 dark:text-amber-400 text-xs font-bold mb-1">
                      <Newspaper className="w-4 h-4" /> AI-POWERED NEWS ANALYSIS
                    </div>
                    <ul className="text-[10px] text-amber-600 dark:text-amber-300 space-y-0.5 ml-6 list-disc">
                      <li>Submit news headline or incident description</li>
                      <li>AI analyzes severity and determines optimal alert radius</li>
                      <li>Automatically creates geofence with reasoning</li>
                    </ul>
                  </div>

                  <div>
                    <label className="block text-xs font-bold text-gray-500 dark:text-slate-400 uppercase mb-1">
                      News Headline / Description *
                    </label>
                    <textarea 
                      className="w-full px-4 py-3 bg-white dark:bg-slate-900 border border-gray-200 dark:border-slate-700 rounded-xl text-gray-900 dark:text-white focus:outline-none focus:ring-2 focus:ring-teal-500 resize-none" 
                      rows="4"
                      placeholder="e.g., Major accident on Pune-Mumbai highway near Lonavala, 5 vehicles involved"
                      value={formData.news_text}
                      onChange={e => setFormData({...formData, news_text: e.target.value})}
                      required
                    ></textarea>
                    <p className="text-[10px] text-gray-400 dark:text-slate-500 mt-1">
                      AI will determine severity, radius, and reasoning automatically.
                    </p>
                  </div>

                  <div>
                    <label className="block text-xs font-bold text-gray-500 dark:text-slate-400 uppercase mb-1">City *</label>
                    <input 
                      type="text" 
                      className="w-full px-4 py-3 bg-white dark:bg-slate-900 border border-gray-200 dark:border-slate-700 rounded-xl text-gray-900 dark:text-white focus:outline-none focus:ring-2 focus:ring-teal-500" 
                      placeholder="e.g., pune"
                      value={formData.news_city} 
                      onChange={e => setFormData({...formData, news_city: e.target.value.toLowerCase()})} 
                      required 
                    />
                  </div>

                  <div>
                    <label className="block text-xs font-bold text-gray-500 dark:text-slate-400 uppercase mb-1">
                      Source URL (Optional)
                    </label>
                    <input 
                      type="url" 
                      className="w-full px-4 py-3 bg-white dark:bg-slate-900 border border-gray-200 dark:border-slate-700 rounded-xl text-gray-900 dark:text-white focus:outline-none focus:ring-2 focus:ring-teal-500" 
                      placeholder="https://..."
                      value={formData.source_url} 
                      onChange={e => setFormData({...formData, source_url: e.target.value})} 
                    />
                  </div>
                </>
              )}

              {/* GEOFENCE (RISK ZONE) TAB */}
              {activeTab === 'GEOFENCE' && (
                <>
                  <div className="bg-orange-50 dark:bg-orange-900/20 p-3 rounded-xl border border-orange-100 dark:border-orange-900/30 mb-4">
                    <div className="flex items-center gap-2 text-orange-700 dark:text-orange-400 text-xs font-bold mb-1">
                      🛡️ RISK ZONE DEFINITION
                    </div>
                    <ul className="text-[10px] text-orange-600 dark:text-orange-300 space-y-0.5 ml-6 list-disc">
                      <li>Define hazardous or restricted areas on the map</li>
                      <li>Auto-generate radius based on risk description</li>
                      <li>Or manually specify exact zone size</li>
                    </ul>
                  </div>

                  <div>
                    <label className="block text-xs font-bold text-gray-500 dark:text-slate-400 uppercase mb-1">Zone Title *</label>
                    <input 
                      type="text" 
                      className="w-full px-4 py-3 bg-white dark:bg-slate-900 border border-gray-200 dark:border-slate-700 rounded-xl text-gray-900 dark:text-white focus:outline-none focus:ring-2 focus:ring-teal-500" 
                      placeholder="e.g., Landslide Prone Area"
                      value={formData.geofence_title} 
                      onChange={e => setFormData({...formData, geofence_title: e.target.value})} 
                      required 
                    />
                  </div>

                  <div>
                    <label className="block text-xs font-bold text-gray-500 dark:text-slate-400 uppercase mb-1">City *</label>
                    <input 
                      type="text" 
                      className="w-full px-4 py-3 bg-white dark:bg-slate-900 border border-gray-200 dark:border-slate-700 rounded-xl text-gray-900 dark:text-white focus:outline-none focus:ring-2 focus:ring-teal-500" 
                      placeholder="e.g., pune"
                      value={formData.city} 
                      onChange={e => setFormData({...formData, city: e.target.value.toLowerCase()})} 
                      required 
                    />
                  </div>

                  {/* Auto-generate radius toggle */}
                  <div className="flex items-center gap-3 p-3 bg-gray-50 dark:bg-slate-900 rounded-xl">
                    <input
                      type="checkbox"
                      id="auto-radius"
                      checked={autoGenerateRadius}
                      onChange={(e) => setAutoGenerateRadius(e.target.checked)}
                      className="w-4 h-4 text-teal-600 rounded focus:ring-2 focus:ring-teal-500"
                    />
                    <label htmlFor="auto-radius" className="text-sm text-gray-700 dark:text-slate-300 flex-1">
                      <span className="font-bold">Auto-generate radius</span>
                      <span className="block text-xs text-gray-500 dark:text-slate-400">AI will determine optimal zone size</span>
                    </label>
                  </div>

                  {!autoGenerateRadius && (
                    <div className="grid grid-cols-2 gap-4">
                      <div>
                        <label className="block text-xs font-bold text-gray-500 dark:text-slate-400 uppercase mb-1">Radius (m)</label>
                        <input 
                          type="number" 
                          className="w-full px-4 py-3 bg-white dark:bg-slate-900 border border-gray-200 dark:border-slate-700 rounded-xl text-gray-900 dark:text-white focus:outline-none focus:ring-2 focus:ring-teal-500" 
                          value={formData.geofence_radius} 
                          onChange={e => setFormData({...formData, geofence_radius: parseInt(e.target.value)})} 
                          min="10" 
                        />
                      </div>
                      <div>
                        <label className="block text-xs font-bold text-gray-500 dark:text-slate-400 uppercase mb-1">Risk Level</label>
                        <select 
                          className="w-full px-4 py-3 bg-white dark:bg-slate-900 border border-gray-200 dark:border-slate-700 rounded-xl text-gray-900 dark:text-white focus:outline-none focus:ring-2 focus:ring-teal-500" 
                          value={formData.risk_level} 
                          onChange={e => setFormData({...formData, risk_level: e.target.value})}
                        >
                          <option value="LOW">Safe</option>
                          <option value="MEDIUM">Caution</option>
                          <option value="HIGH">Danger</option>
                          <option value="CRITICAL">Critical</option>
                        </select>
                      </div>
                    </div>
                  )}

                  <div>
                    <label className="block text-xs font-bold text-gray-500 dark:text-slate-400 uppercase mb-1">
                      Description (helps AI if auto-generating)
                    </label>
                    <textarea 
                      className="w-full px-4 py-3 bg-white dark:bg-slate-900 border border-gray-200 dark:border-slate-700 rounded-xl text-gray-900 dark:text-white focus:outline-none focus:ring-2 focus:ring-teal-500 resize-none" 
                      rows="3"
                      placeholder="Describe the risk or hazard..."
                      value={formData.geofence_description}
                      onChange={e => setFormData({...formData, geofence_description: e.target.value})}
                    ></textarea>
                  </div>
                </>
              )}

              {/* UNIT TAB */}
              {activeTab === 'UNIT' && (
                <>
                  <div className="bg-blue-50 dark:bg-blue-900/20 p-3 rounded-xl border border-blue-100 dark:border-blue-900/30 mb-4">
                    <div className="flex items-center gap-2 text-blue-700 dark:text-blue-400 text-xs font-bold mb-1">
                      🚓 EMERGENCY UNIT REGISTRATION
                    </div>
                    <ul className="text-[10px] text-blue-600 dark:text-blue-300 space-y-0.5 ml-6 list-disc">
                      <li>Register police, medical, or rescue units on map</li>
                      <li>Visible to tourists for emergency assistance</li>
                      <li>Enables quick unit dispatch during incidents</li>
                    </ul>
                  </div>

                  <div>
                    <label className="block text-xs font-bold text-gray-500 dark:text-slate-400 uppercase mb-1">Unit Name</label>
                    <input 
                      type="text" 
                      className="w-full px-4 py-3 bg-white dark:bg-slate-900 border border-gray-200 dark:border-slate-700 rounded-xl text-gray-900 dark:text-white focus:outline-none focus:ring-2 focus:ring-teal-500" 
                      placeholder="e.g., Police Station - Shivaji Nagar"
                      value={formData.unit_name} 
                      onChange={e => setFormData({...formData, unit_name: e.target.value})} 
                    />
                  </div>
                  <div>
                    <label className="block text-xs font-bold text-gray-500 dark:text-slate-400 uppercase mb-1">Type</label>
                    <select 
                      className="w-full px-4 py-3 bg-white dark:bg-slate-900 border border-gray-200 dark:border-slate-700 rounded-xl text-gray-900 dark:text-white focus:outline-none focus:ring-2 focus:ring-teal-500" 
                      value={formData.unit_type} 
                      onChange={e => setFormData({...formData, unit_type: e.target.value})}
                    >
                      <option value="POLICE">Police</option>
                      <option value="MEDICAL">Medical</option>
                      <option value="RESCUE">Rescue</option>
                    </select>
                  </div>
                </>
              )}

              {/* MASS SOS TAB */}
              {activeTab === 'MASS_SOS' && (
                <div className="bg-red-50 dark:bg-red-900/20 p-4 rounded-xl border border-red-100 dark:border-red-900/30 mb-4">
                  <div className="flex items-center gap-2 mb-2 text-red-700 dark:text-red-400 font-bold text-sm">
                    <AlertTriangle className="w-4 h-4" /> EMERGENCY BROADCAST
                  </div>
                  <ul className="text-xs text-red-600 dark:text-red-300 mb-4 space-y-1 ml-6 list-disc">
                    <li>Trigger CRITICAL SOS for all users within radius</li>
                    <li>Used for disasters, terror attacks, or mass evacuations</li>
                    <li>Sends push notifications with evacuation instructions</li>
                  </ul>
                  <div className="space-y-4">
                    <div>
                      <label className="block text-xs font-bold text-gray-500 dark:text-slate-400 uppercase mb-1">Disaster Type</label>
                      <select 
                        className="w-full px-4 py-3 bg-white dark:bg-slate-900 border border-red-200 dark:border-red-900/50 rounded-xl text-gray-900 dark:text-white" 
                        value={formData.emergency_type} 
                        onChange={e => setFormData({...formData, emergency_type: e.target.value})}
                      >
                        <option value="EARTHQUAKE">Earthquake</option>
                        <option value="FLOOD">Flood</option>
                        <option value="FIRE">Fire</option>
                        <option value="TSUNAMI">Tsunami</option>
                        <option value="TERRORIST_ATTACK">Security Threat</option>
                      </select>
                    </div>
                    <div>
                      <label className="block text-xs font-bold text-gray-500 dark:text-slate-400 uppercase mb-1">Radius (Meters)</label>
                      <input 
                        type="number" 
                        className="w-full px-4 py-3 bg-white dark:bg-slate-900 border border-red-200 dark:border-red-900/50 rounded-xl text-gray-900 dark:text-white" 
                        value={formData.mass_radius} 
                        onChange={e => setFormData({...formData, mass_radius: parseInt(e.target.value)})} 
                        min="100" 
                        max="50000" 
                      />
                    </div>
                  </div>
                </div>
              )}

              {/* DESCRIPTION FIELD (Shared for most tabs) */}
              {activeTab !== 'NEWS' && activeTab !== 'GEOFENCE' && (
                <div>
                  <label className="block text-xs font-bold text-gray-500 dark:text-slate-400 uppercase mb-1">
                    {activeTab === 'MASS_SOS' ? 'Broadcast Message' : 'Description'}
                  </label>
                  <textarea 
                    className="w-full px-4 py-3 bg-white dark:bg-slate-900 border border-gray-200 dark:border-slate-700 rounded-xl text-gray-900 dark:text-white focus:outline-none focus:ring-2 focus:ring-teal-500 resize-none" 
                    rows="3"
                    placeholder={activeTab === 'MASS_SOS' ? "Evacuate to high ground..." : "Additional details..."}
                    value={formData.description}
                    onChange={e => setFormData({...formData, description: e.target.value})}
                  ></textarea>
                </div>
              )}

              <div className="pt-2">
                <button 
                  type="submit" 
                  disabled={addItemMutation.isPending}
                  className={`w-full btn-primary flex justify-center items-center gap-2 text-white font-bold py-3 rounded-xl transition-all ${
                    activeTab === 'MASS_SOS' 
                      ? 'bg-gradient-to-r from-red-600 to-orange-600 hover:from-red-700 hover:to-orange-700 shadow-red-200' 
                      : activeTab === 'NEWS'
                      ? 'bg-gradient-to-r from-amber-600 to-orange-600 hover:from-amber-700 hover:to-orange-700'
                      : 'bg-teal-600 hover:bg-teal-700'
                  } ${addItemMutation.isPending ? 'opacity-50 cursor-not-allowed' : ''}`}
                >
                  {addItemMutation.isPending ? (
                    <span className="flex items-center gap-2">
                      <svg className="animate-spin h-5 w-5" viewBox="0 0 24 24">
                        <circle className="opacity-25" cx="12" cy="12" r="10" stroke="currentColor" strokeWidth="4" fill="none"></circle>
                        <path className="opacity-75" fill="currentColor" d="M4 12a8 8 0 018-8V0C5.373 0 0 5.373 0 12h4zm2 5.291A7.962 7.962 0 014 12H0c0 3.042 1.135 5.824 3 7.938l3-2.647z"></path>
                      </svg>
                      Processing...
                    </span>
                  ) : (
                    <>
                      {activeTab === 'NEWS' && <Zap className="w-5 h-5" />}
                      {activeTab === 'MASS_SOS' ? 'BROADCAST ALERT' : activeTab === 'NEWS' ? 'Analyze & Create' : 'Add to Map'}
                    </>
                  )}
                </button>
              </div>
            </form>
          </div>
        </motion.div>
      </div>
    </AnimatePresence>
  );
};