// src/components/auth/AuthorityLogin.jsx
import { useState, useEffect } from 'react';
import { useNavigate } from 'react-router-dom';
import { Shield, AlertCircle } from 'lucide-react';
import { useAuth } from '../../hooks/useAuth';
import { motion } from 'framer-motion';

export const AuthorityLogin = () => {
  const navigate = useNavigate();
  const { login, isAuthenticated, isLoading, error, clearError } = useAuth();
  const [password, setPassword] = useState('');
  const [askPassword, setAskPassword] = useState(false);

  // The first try goes without a password: on the owner's own computer that is enough.
  const enter = async (word) => {
    clearError();
    try {
      await login(word);
      navigate('/', { replace: true });
    } catch (err) {
      if (err.needsPassword && !askPassword) {
        setAskPassword(true);
        clearError();
      }
    }
  };

  useEffect(() => {
    if (isAuthenticated) navigate('/', { replace: true });
    else enter();
  }, []);

  const onSubmit = (event) => {
    event.preventDefault();
    enter(password);
  };

  return (
    <div className="min-h-screen bg-gray-50 flex items-center justify-center p-4 relative overflow-hidden">
      <div className="absolute top-0 left-0 w-full h-full bg-gradient-to-br from-teal-50 to-blue-50 opacity-50 z-0"></div>
      
      <motion.div
        initial={{ opacity: 0, y: 20 }}
        animate={{ opacity: 1, y: 0 }}
        className="max-w-md w-full relative z-10"
      >
        <div className="text-center mb-8">
          <div className="inline-flex items-center justify-center w-20 h-20 bg-white rounded-3xl shadow-lg shadow-teal-100 mb-4 border border-gray-100">
            <Shield className="w-10 h-10 text-teal-600" />
          </div>
          <h1 className="text-3xl font-bold text-gray-900 mb-2">Authority Panel</h1>
          <p className="text-gray-500">Digital Tourist ID System</p>
        </div>

        <div className="bg-white rounded-3xl shadow-xl border border-gray-100 p-8">
          <h2 className="text-xl font-bold text-gray-800 mb-6 text-center">Secure Access</h2>

          {error && (
            <div className="mb-6 p-4 bg-red-50 border border-red-100 rounded-xl">
              <div className="flex items-start gap-2">
                <AlertCircle className="w-5 h-5 text-red-600 flex-shrink-0 mt-0.5" />
                <div className="flex-1">
                  <p className="text-red-700 text-sm whitespace-pre-line font-medium">
                    {error}
                  </p>
                </div>
              </div>
            </div>
          )}

          <form onSubmit={onSubmit}>
            {askPassword && (
              <label className="block mb-4">
                <span className="text-sm font-medium text-gray-700">Desk password</span>
                <input
                  type="password"
                  autoComplete="current-password"
                  autoFocus
                  value={password}
                  onChange={(event) => setPassword(event.target.value)}
                  className="mt-1 w-full rounded-xl border border-gray-200 px-4 py-3 text-gray-900 focus:border-teal-600 focus:outline-none focus:ring-2 focus:ring-teal-600/20"
                />
              </label>
            )}
            <button
              type="submit"
              disabled={isLoading}
              className="w-full bg-teal-600 hover:bg-teal-700 disabled:bg-gray-300 disabled:cursor-not-allowed text-white font-bold py-4 px-6 rounded-xl transition-all flex items-center justify-center gap-3 shadow-md shadow-teal-600/20 active:scale-95"
            >
              {isLoading ? (
                <>
                  <div className="w-5 h-5 border-2 border-white/50 border-t-white rounded-full animate-spin" />
                  Signing in...
                </>
              ) : (
                <>
                  <Shield className="w-5 h-5" />
                  Open the desk
                </>
              )}
            </button>
          </form>
        </div>
      </motion.div>
    </div>
  );
};