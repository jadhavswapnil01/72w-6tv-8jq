// Calculate distance between two points using Haversine formula
export const calculateDistance = (lat1, lon1, lat2, lon2) => {
  const R = 6371; // Earth's radius in kilometers
  const dLat = toRad(lat2 - lat1);
  const dLon = toRad(lon2 - lon1);
  
  const a =
    Math.sin(dLat / 2) * Math.sin(dLat / 2) +
    Math.cos(toRad(lat1)) * Math.cos(toRad(lat2)) *
    Math.sin(dLon / 2) * Math.sin(dLon / 2);
  
  const c = 2 * Math.atan2(Math.sqrt(a), Math.sqrt(1 - a));
  const distance = R * c;
  
  return distance;
};

const toRad = (degrees) => {
  return degrees * (Math.PI / 180);
};

// Find nearest entity to a location
export const findNearestEntity = (lat, lon, entities) => {
  if (!entities || entities.length === 0) return null;

  let nearest = null;
  let minDistance = Infinity;

  entities.forEach(entity => {
    const distance = calculateDistance(lat, lon, entity.latitude, entity.longitude);
    if (distance < minDistance) {
      minDistance = distance;
      nearest = { ...entity, distance };
    }
  });

  return nearest;
};

// Format distance for display
export const formatDistance = (distanceKm) => {
  if (distanceKm < 1) {
    return `${Math.round(distanceKm * 1000)}m`;
  }
  return `${distanceKm.toFixed(1)}km`;
};