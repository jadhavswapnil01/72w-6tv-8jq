import { useState, useRef, useEffect } from 'react';
import { useLocation } from 'react-router-dom'; 
import { Camera, Search, AlertTriangle, User, Phone, Lock, Unlock, FileText, Activity, Upload, Smartphone, XCircle } from 'lucide-react';
import axios from '../../api/axios';
import { medicalAPI } from '../../api/medical';

// --- Identity Card Component (Sathi Theme) ---
const IdentityCard = ({ tourist }) => (
  <div className="relative w-full max-w-md mx-auto bg-gradient-to-br from-teal-500 to-emerald-600 dark:from-teal-600 dark:to-emerald-800 rounded-2xl shadow-xl overflow-hidden text-white font-sans transition-all duration-300">
    {/* Card Header / Chip */}
    <div className="p-6 pb-0 flex justify-between items-start">
        <div className="flex items-center gap-3">
            <div className="w-10 h-10 bg-white/20 backdrop-blur-md rounded-lg flex items-center justify-center border border-white/30 shadow-inner">
                <span className="text-2xl">🇮🇳</span>
            </div>
            <div>
                <h3 className="text-lg font-bold tracking-wider text-white">DIGITAL TOURIST ID</h3>
                <p className="text-[10px] opacity-80 uppercase tracking-widest text-teal-50">Govt. Verified</p>
            </div>
        </div>
        <div className="w-12 h-9 rounded-md border border-white/40 flex items-center justify-center bg-white/10 backdrop-blur-sm">
             <div className="w-8 h-6 border border-yellow-400/50 rounded-sm bg-yellow-400/20"></div>
        </div>
    </div>

    {/* Card Body */}
    <div className="p-6 flex gap-6">
        {/* Photo */}
        <div className="w-28 h-32 bg-white/10 rounded-xl overflow-hidden border-2 border-white/30 flex-shrink-0 relative shadow-lg">
             {tourist.profile_photo_cid ? (
                 <img src={`https://ipfs.io/ipfs/${tourist.profile_photo_cid}`} alt="User" className="w-full h-full object-cover" />
             ) : (
                 <div className="w-full h-full flex items-center justify-center bg-white/10 text-white/50">
                    <User className="w-12 h-12" />
                 </div>
             )}
        </div>

        {/* Details */}
        <div className="flex-1 space-y-3">
             <div>
                <p className="text-[10px] opacity-70 uppercase tracking-wide text-teal-50">Name</p>
                <p className="font-bold text-lg leading-tight text-white">{tourist.profile.name}</p>
             </div>
             <div>
                <p className="text-[10px] opacity-70 uppercase tracking-wide text-teal-50">DTID Token</p>
                <p className="font-mono text-sm tracking-wide opacity-90 text-white">{tourist.dtid}</p>
             </div>
             <div className="flex justify-between">
                 <div>
                    <p className="text-[10px] opacity-70 uppercase tracking-wide text-teal-50">DOB / Gender</p>
                    <p className="font-medium text-sm text-white">{tourist.profile.age_group || 'N/A'} • {tourist.profile.gender || 'N/A'}</p>
                 </div>
             </div>
        </div>
    </div>
    
    {/* Holographic Strip Effect */}
    <div className="h-1 bg-gradient-to-r from-transparent via-white/40 to-transparent w-full opacity-50"></div>
    
    {/* Contact & Status Footer */}
    <div className="px-6 py-4 bg-black/20 backdrop-blur-md flex justify-between items-center text-xs border-t border-white/10">
        <div className="flex items-center gap-2">
            <Smartphone className="w-3.5 h-3.5 opacity-80" />
            <span className="font-mono tracking-wider font-semibold text-white">{tourist.profile.mobile_number || 'N/A'}</span>
        </div>
        <div className="flex items-center gap-2 bg-black/30 px-2 py-1 rounded-full">
            <div className={`w-2 h-2 rounded-full ${tourist.status === 'ACTIVE' ? 'bg-green-400 shadow-[0_0_8px_#4ade80]' : 'bg-red-400'}`}></div>
            <span className="font-bold text-white">{tourist.status}</span>
        </div>
    </div>
  </div>
);

export const EmergencyAccess = () => {
  const location = useLocation(); 
  const [searchMethod, setSearchMethod] = useState('dtid');
  const [searchValue, setSearchValue] = useState('');
  const [reason, setReason] = useState('');
  
  // Image States
  const [photoFile, setPhotoFile] = useState(null);
  const [capturedImage, setCapturedImage] = useState(null); // Used for both uploaded and captured previews
  const [isCapturing, setIsCapturing] = useState(false);
  
  const [isLoading, setIsLoading] = useState(false);
  const [result, setResult] = useState(null);
  const [error, setError] = useState(null);
  
  // Medical Data States
  const [medicalLoading, setMedicalLoading] = useState(false);
  const [medicalData, setMedicalData] = useState(null);
  const [medicalError, setMedicalError] = useState(null);

  const videoRef = useRef(null);
  const canvasRef = useRef(null);
  const [mediaStream, setMediaStream] = useState(null); // Track the stream to stop it later

  // Auto-fill logic
  useEffect(() => {
    if (location.state) {
      if (location.state.dtid) {
        setSearchMethod('dtid');
        setSearchValue(location.state.dtid);
      }
      if (location.state.reason) {
        setReason(location.state.reason);
      }
    }
    // Cleanup function when component unmounts
    return () => {
      stopCameraStream();
    };
  }, [location.state]);

  // --- CAMERA LOGIC ---

  // Effect to handle camera start/stop when isCapturing changes
  useEffect(() => {
    if (isCapturing) {
        startCamera();
    } else {
        stopCameraStream();
    }
  }, [isCapturing]);

  const startCamera = async () => {
    try {
        setError(null);
        if (mediaStream) {
            stopCameraStream(); // Ensure clean state
        }

        const stream = await navigator.mediaDevices.getUserMedia({ 
            video: { facingMode: 'user', width: { ideal: 640 } }, 
            audio: false 
        });
        
        setMediaStream(stream);

        // We use a small timeout to ensure the ref is attached to the DOM
        setTimeout(() => {
             if (videoRef.current) {
                videoRef.current.srcObject = stream;
                videoRef.current.setAttribute("playsinline", true); 
                videoRef.current.play().catch(e => console.error("Play error:", e));
            }
        }, 100);

    } catch (err) {
        console.error("Camera Access Error:", err);
        setError("Unable to access camera. Please check permissions.");
        setIsCapturing(false);
    }
  };

  const stopCameraStream = () => {
    if (mediaStream) {
        mediaStream.getTracks().forEach(track => track.stop());
        setMediaStream(null);
    }
    if (videoRef.current) {
        videoRef.current.srcObject = null;
    }
  };

  const capturePhoto = () => {
    if (videoRef.current && canvasRef.current) {
      const video = videoRef.current;
      const canvas = canvasRef.current;
      
      // Set canvas dimensions to match video stream
      canvas.width = video.videoWidth;
      canvas.height = video.videoHeight;
      
      const ctx = canvas.getContext('2d');
      ctx.drawImage(video, 0, 0, canvas.width, canvas.height);
      
      // Get base64 string
      const dataUrl = canvas.toDataURL('image/jpeg', 0.8);
      setCapturedImage(dataUrl);
      setIsCapturing(false); // Close camera view
    }
  };

  // --- UPLOAD LOGIC ---

  const handlePhotoSelect = (e) => {
    if (e.target.files && e.target.files[0]) {
      const file = e.target.files[0];
      setPhotoFile(file);
      
      // Generate preview immediately
      const reader = new FileReader();
      reader.onload = (ev) => setCapturedImage(ev.target.result);
      reader.readAsDataURL(file);
    }
  };

  // --- API LOGIC ---

  const handleSearch = async () => {
    if (!reason || reason.length < 5) { 
        setError('Valid emergency reason is required.'); 
        return; 
    }
    
    setIsLoading(true);
    setError(null);
    setResult(null);
    setMedicalData(null); 

    try {
      const requestData = {
        search_method: (searchMethod === 'photo_upload' || searchMethod === 'photo_capture') ? 'photo' : searchMethod,
        reason: reason,
        include_medical: false
      };

      if (searchMethod.includes('photo')) {
        if (!capturedImage) {
            throw new Error("No photo provided. Please upload or capture an image.");
        }
        // Extract Base64 string (remove data:image/jpeg;base64, prefix)
        const base64String = capturedImage.includes(',') ? capturedImage.split(',')[1] : capturedImage;
        requestData.search_photo = base64String;
      } else if (searchMethod === 'dtid') {
        requestData.dtid = searchValue;
      } else if (searchMethod === 'ble_hash') {
        requestData.ble_hash = searchValue;
      }

      const response = await axios.post('/access/emergency-access', requestData);
      setResult(response.data);
    } catch (err) {
      console.error("Search failed:", err);
      setError(err.response?.data?.detail || err.message || 'Emergency access failed');
    } finally {
      setIsLoading(false);
    }
  };

  const handleFetchMedical = async () => {
    if (!result?.tourist?.dtid) return;
    setMedicalLoading(true);
    try {
      const response = await medicalAPI.authorityEmergencyAccess({
        tourist_id: result.tourist.dtid,
        reason: reason
      });
      if (response.success && response.records) {
        const enrichedRecords = await Promise.all(response.records.map(async (rec) => {
            try {
                const analysis = await medicalAPI.getRecordAnalysis(rec.file_hash, rec.access_token);
                return { ...rec, ...analysis };
            } catch (e) { return rec; }
        }));
        setMedicalData({ ...response, records: enrichedRecords });
      }
    } catch (err) {
      setMedicalError(err.response?.data?.detail || 'Failed to retrieve medical records');
    } finally {
      setMedicalLoading(false);
    }
  };

  return (
    <div className="max-w-7xl mx-auto space-y-8">
      {/* Search Form (Light/Dark aware) */}
      <div className="bg-white dark:bg-slate-800 border border-gray-200 dark:border-slate-700 rounded-3xl p-6 shadow-sm transition-colors duration-300">
        <h2 className="text-xl font-bold text-gray-900 dark:text-white mb-6">Identification Method</h2>
        
        {/* Method Selection */}
        <div className="grid grid-cols-2 md:grid-cols-4 gap-4 mb-8">
          {[
            { id: 'dtid', icon: Search, label: 'DTID Token' },
            { id: 'photo_upload', icon: Upload, label: 'Upload Photo' },
            { id: 'photo_capture', icon: Camera, label: 'Capture Photo' },
            { id: 'ble_hash', icon: Activity, label: 'BLE Hash' }
          ].map((method) => (
            <button
              key={method.id}
              onClick={() => {
                setSearchMethod(method.id);
                // Clear previous data when switching methods
                if (!method.id.includes('photo')) { setCapturedImage(null); setPhotoFile(null); }
                setIsCapturing(false); // Ensure camera stops if switching away
              }}
              className={`p-4 rounded-xl border-2 transition-all flex flex-col items-center gap-2 ${
                searchMethod === method.id
                  ? 'border-red-500 bg-red-50 dark:bg-red-900/20 text-red-700 dark:text-red-400'
                  : 'border-gray-100 dark:border-slate-700 hover:border-gray-200 dark:hover:border-slate-600 bg-gray-50 dark:bg-slate-900 text-gray-600 dark:text-slate-300'
              }`}
            >
              <method.icon className={`w-6 h-6 ${searchMethod === method.id ? 'text-red-500 dark:text-red-400' : 'text-gray-400 dark:text-slate-500'}`} />
              <span className="text-sm font-semibold">{method.label}</span>
            </button>
          ))}
        </div>

        {/* Inputs */}
        <div className="space-y-6">
          
          {/* UPLOAD UI */}
          {searchMethod === 'photo_upload' && (
             <div className="border-2 border-dashed border-gray-300 dark:border-slate-600 rounded-2xl p-8 hover:border-red-400 dark:hover:border-red-500 hover:bg-red-50/10 transition-all text-center relative group cursor-pointer">
                <input 
                    type="file" 
                    accept="image/*" 
                    onChange={handlePhotoSelect} 
                    onClick={(e) => e.target.value = null} // Allow re-selecting same file
                    className="absolute inset-0 w-full h-full opacity-0 z-10 cursor-pointer" 
                />
                {capturedImage ? (
                   <div className="flex flex-col items-center">
                       <img src={capturedImage} alt="Preview" className="w-48 h-48 object-cover rounded-xl mx-auto shadow-md mb-2" />
                       <span className="text-green-600 dark:text-green-400 font-bold text-sm">Image Selected</span>
                       <span className="text-xs text-gray-400">Click to change</span>
                   </div>
                ) : (
                   <div className="text-gray-500 dark:text-slate-400 flex flex-col items-center">
                       <Upload className="w-8 h-8 mx-auto mb-2" /> 
                       <span>Click or Drag to Upload Image</span>
                   </div>
                )}
             </div>
          )}

          {/* CAPTURE UI */}
          {searchMethod === 'photo_capture' && (
            <div className="space-y-4">
                <div className="relative bg-black rounded-2xl overflow-hidden h-[400px] flex items-center justify-center border border-gray-300 dark:border-slate-600">
                  {isCapturing ? (
                    <video 
                        ref={videoRef} 
                        autoPlay 
                        playsInline 
                        muted
                        className="w-full h-full object-cover transform scale-x-[-1]" 
                    />
                  ) : capturedImage ? (
                    <img src={capturedImage} alt="Captured" className="w-full h-full object-cover" />
                  ) : (
                    <div className="text-gray-500 dark:text-slate-500 flex flex-col items-center">
                        <Camera className="w-12 h-12 opacity-30 mb-2" /> 
                        <span>Camera Inactive</span>
                    </div>
                  )}
                  <canvas ref={canvasRef} className="hidden" />
                </div>
                
                <div className="flex gap-3">
                   {!isCapturing && (
                       <button onClick={() => setIsCapturing(true)} className="flex-1 px-4 py-3 bg-blue-600 hover:bg-blue-700 text-white rounded-xl font-bold transition-colors">
                           {capturedImage ? "Retake Photo" : "Start Camera"}
                       </button>
                   )}
                   
                   {isCapturing && (
                       <>
                           <button onClick={capturePhoto} className="flex-1 px-4 py-3 bg-green-600 hover:bg-green-700 text-white rounded-xl font-bold transition-colors">Capture</button>
                           <button onClick={() => setIsCapturing(false)} className="px-6 py-3 bg-gray-200 dark:bg-slate-700 text-gray-800 dark:text-white rounded-xl font-bold transition-colors">Cancel</button>
                       </>
                   )}
                </div>
            </div>
          )}

          {/* TEXT INPUTS */}
          {(searchMethod === 'dtid' || searchMethod === 'ble_hash') && (
            <input
                type="text"
                value={searchValue}
                onChange={(e) => setSearchValue(e.target.value)}
                placeholder={searchMethod === 'dtid' ? "DTID-..." : "BLE Hash..."}
                className="w-full bg-gray-50 dark:bg-slate-900 border border-gray-200 dark:border-slate-700 rounded-xl px-4 py-3 text-gray-900 dark:text-white focus:outline-none focus:ring-2 focus:ring-red-500"
            />
          )}

          <textarea
             value={reason}
             onChange={(e) => setReason(e.target.value)}
             placeholder="Emergency Reason (Required)..."
             rows={2}
             className="w-full bg-gray-50 dark:bg-slate-900 border border-gray-200 dark:border-slate-700 rounded-xl px-4 py-3 text-gray-900 dark:text-white focus:outline-none focus:ring-2 focus:ring-red-500 resize-none"
          />

          <button onClick={handleSearch} disabled={isLoading} className="w-full bg-red-600 hover:bg-red-700 text-white font-bold py-4 px-6 rounded-xl transition-all shadow-md active:scale-95">
             {isLoading ? "Accessing..." : "Execute Emergency Access"}
          </button>
        </div>
        {error && <p className="text-red-500 mt-4 text-center font-medium bg-red-50 dark:bg-red-900/10 p-3 rounded-lg border border-red-100 dark:border-red-900/30">{error}</p>}
      </div>

      {/* Results */}
      {result && (
        <div className="grid grid-cols-1 lg:grid-cols-2 gap-8 animate-in fade-in slide-in-from-bottom-4">
           {/* LEFT: ID CARD & INFO */}
           <div className="space-y-6">
               <IdentityCard tourist={result.tourist} />
               
               <div className="bg-white dark:bg-slate-800 border border-gray-200 dark:border-slate-700 rounded-3xl p-6 shadow-sm">
                   <h3 className="text-lg font-bold text-gray-900 dark:text-white mb-4">Contact Details</h3>
                   
                   <InfoRow label="Mobile Number" value={result.tourist.profile.mobile_number} highlight />
                   <InfoRow label="Email" value={result.tourist.profile.email} />
                   
                   {result.tourist.profile.emergency_contacts?.length > 0 && (
                      <div className="mt-4 space-y-2">
                         <p className="text-xs text-gray-500 dark:text-slate-400 uppercase font-bold tracking-wide">Emergency Contacts</p>
                         {result.tourist.profile.emergency_contacts.map((c, i) => (
                            <div key={i} className="flex justify-between p-3 bg-red-50 dark:bg-red-900/20 border border-red-100 dark:border-red-900/30 rounded-xl">
                               <div><p className="font-bold text-gray-900 dark:text-white">{c.name}</p><p className="text-xs text-red-500 dark:text-red-400">{c.relationship}</p></div>
                               <a href={`tel:${c.phone}`} className="text-red-600 dark:text-red-400 font-bold bg-white dark:bg-slate-900 px-3 py-1 rounded shadow-sm border border-red-100 dark:border-slate-700">{c.phone}</a>
                            </div>
                         ))}
                      </div>
                   )}
               </div>
           </div>

           {/* RIGHT: MEDICAL */}
           <div className="space-y-6">
              {!medicalData ? (
                 <div className="h-full min-h-[400px] bg-white dark:bg-slate-800 border-2 border-dashed border-red-200 dark:border-red-900/40 rounded-3xl p-8 flex flex-col items-center justify-center text-center">
                    <Lock className="w-12 h-12 text-red-500 dark:text-red-400 mb-4" />
                    <h3 className="text-xl font-bold text-gray-900 dark:text-white">Restricted Medical Data</h3>
                    <p className="text-gray-500 dark:text-slate-400 mb-6 text-sm">Encrypted. Requires authority audit log.</p>
                    <button onClick={handleFetchMedical} disabled={medicalLoading} className="px-6 py-3 bg-red-600 hover:bg-red-700 text-white font-bold rounded-xl shadow-lg transition-all active:scale-95">
                       {medicalLoading ? 'Decrypting...' : 'Unlock Records'}
                    </button>
                 </div>
              ) : (
                 <div className="bg-white dark:bg-slate-800 border border-gray-200 dark:border-slate-700 rounded-3xl overflow-hidden shadow-lg h-full">
                    <div className="bg-red-50 dark:bg-red-900/20 p-6 border-b border-red-100 dark:border-red-900/30 flex justify-between items-center">
                       <h3 className="text-lg font-bold text-red-900 dark:text-red-200 flex items-center gap-2"><Activity className="w-5 h-5" /> Medical History</h3>
                       <span className="bg-white dark:bg-slate-900 text-red-600 dark:text-red-400 text-xs font-bold px-2 py-1 rounded border border-red-200 dark:border-red-800 flex gap-1"><Unlock className="w-3 h-3" /> DECRYPTED</span>
                    </div>
                    <div className="p-6 space-y-4">
                       {result.tourist.profile.medical_conditions && (
                          <div className="p-4 bg-amber-50 dark:bg-amber-900/20 border border-amber-100 dark:border-amber-900/30 rounded-xl">
                             <h5 className="font-bold text-amber-800 dark:text-amber-200 text-xs mb-1 uppercase tracking-wide">Conditions</h5>
                             <p className="text-amber-900 dark:text-amber-100 font-medium">{result.tourist.profile.medical_conditions}</p>
                          </div>
                       )}
                       
                       {medicalData.records?.map((rec, i) => (
                           <div key={i} className="border border-gray-100 dark:border-slate-700 p-3 rounded-xl bg-gray-50 dark:bg-slate-900/50 flex justify-between items-center">
                               <div className="flex gap-3 items-center">
                                  <div className="p-2 bg-blue-100 dark:bg-blue-900/30 rounded-lg text-blue-600 dark:text-blue-400"><FileText className="w-5 h-5" /></div>
                                  <div>
                                     <p className="font-bold text-gray-900 dark:text-white text-sm">{rec.filename}</p>
                                     <p className="text-xs text-gray-500 dark:text-slate-400">{rec.record_type}</p>
                                  </div>
                               </div>
                               <button className="text-xs font-bold text-teal-600 dark:text-teal-400 hover:underline">View</button>
                           </div>
                       ))}
                    </div>
                 </div>
              )}
           </div>
        </div>
      )}
    </div>
  );
};

const InfoRow = ({ label, value, highlight }) => (
  <div className="flex justify-between py-3 border-b border-gray-100 dark:border-slate-700 last:border-0 group">
     <span className="text-sm font-medium text-gray-500 dark:text-slate-400 group-hover:text-teal-600 dark:group-hover:text-teal-400 transition-colors">{label}</span>
     <span className={`text-sm text-gray-900 dark:text-white font-semibold ${highlight ? 'text-teal-600 dark:text-teal-400' : ''}`}>{value || 'N/A'}</span>
  </div>
);