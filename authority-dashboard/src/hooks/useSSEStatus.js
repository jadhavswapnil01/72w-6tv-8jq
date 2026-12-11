import { useSyncExternalStore } from 'react';

export const useSSEStatus = () => {
  return useSyncExternalStore(
    (callback) => {
      window.addEventListener('storage', callback);
      return () => window.removeEventListener('storage', callback);
    },
    () => sessionStorage.getItem('sse_connected') === 'true'
  );
};
