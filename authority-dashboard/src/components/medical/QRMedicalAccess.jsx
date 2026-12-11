import { useState, useRef, useEffect } from 'react';
import { 
  QrCode, FileText, Download, AlertTriangle, CheckCircle, 
  XCircle, Camera, Heart, Activity, Pill, Stethoscope, 
  List, AlertOctagon, Lightbulb, ClipboardList 
} from 'lucide-react';
import axios from '../../api/axios';
import jsQR from 'jsqr';

export const QRMedicalAccess = () => {
  const [accessToken, setAccessToken] = useState('');
  const [isScanning, setIsScanning] = useState(false);
  const [records, setRecords] = useState(null);
  const [error, setError] = useState(null);
  const [isLoading, setIsLoading] = useState(false);
  const [selectedRecord, setSelectedRecord] = useState(null);
  
  // Updated Tabs to match App Structure
  const [activeTab, setActiveTab] = useState('foryou'); // 'foryou', 'medical', 'risks'

  const videoRef = useRef(null);
  const canvasRef = useRef(null);
  const streamRef = useRef(null);
  const animationFrameRef = useRef(null);

  useEffect(() => {
    return () => stopScanner();
  }, []);

  useEffect(() => {
    if (isScanning) {
      startCameraStream();
    } else {
      stopCameraStream();
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [isScanning]);

  const startCameraStream = async () => {
    try {
      await new Promise(resolve => setTimeout(resolve, 100));
      const stream = await navigator.mediaDevices.getUserMedia({
        video: { facingMode: 'environment', width: { ideal: 1280 }, height: { ideal: 720 } }
      });
      
      if (videoRef.current) {
        videoRef.current.srcObject = stream;
        videoRef.current.setAttribute("playsinline", true);
        streamRef.current = stream;
        setError(null);
        
        videoRef.current.onloadedmetadata = () => {
          videoRef.current.play().catch(e => console.error("Play error:", e));
          requestAnimationFrame(scanQRCode);
        };
      }
    } catch (err) {
      console.error("Camera Error:", err);
      setError('Camera access denied. Please allow permissions or use manual token entry.');
      setIsScanning(false);
    }
  };

  const stopCameraStream = () => {
    if (animationFrameRef.current) cancelAnimationFrame(animationFrameRef.current);
    if (streamRef.current) {
      streamRef.current.getTracks().forEach(track => track.stop());
      streamRef.current = null;
    }
    if (videoRef.current) {
      videoRef.current.srcObject = null;
    }
  };

  const handleTokenSubmit = async (tokenOverride = null) => {
    const tokenToUse = typeof tokenOverride === 'string' ? tokenOverride : accessToken;

    if (!tokenToUse || tokenToUse.length < 8) {
      setError('Please enter a valid access token (min 8 chars).');
      return;
    }

    if (tokenOverride) setAccessToken(tokenOverride);

    setIsLoading(true);
    setError(null);

    try {
      const response = await axios.post('/medical/access-record', { token: tokenToUse });
      setRecords(response.data);
      
      if (response.data.records) {
        const enrichedRecords = await Promise.all(
          response.data.records.map(async (record) => {
            try {
              const analysisResponse = await axios.get(`/medical/record-analysis/${record.file_hash}/${tokenToUse}`);
              return { ...record, fullAnalysis: analysisResponse.data };
            } catch (err) {
              return record;
            }
          })
        );
        setRecords({ ...response.data, records: enrichedRecords });
      }
    } catch (err) {
      setError(err.response?.data?.detail || 'Failed to access medical records. Token may be invalid or expired.');
    } finally {
      setIsLoading(false);
    }
  };

  const startQRScanner = () => {
    setIsScanning(true);
    setError(null);
  };

  const scanQRCode = () => {
    if (!videoRef.current || !canvasRef.current || !streamRef.current) return;
    
    const video = videoRef.current;
    const canvas = canvasRef.current;
    const context = canvas.getContext('2d');

    if (video.readyState === video.HAVE_ENOUGH_DATA) {
      canvas.height = video.videoHeight;
      canvas.width = video.videoWidth;
      context.drawImage(video, 0, 0, canvas.width, canvas.height);
      
      const imageData = context.getImageData(0, 0, canvas.width, canvas.height);
      const code = jsQR(imageData.data, imageData.width, imageData.height, {
        inversionAttempts: "dontInvert",
      });

      if (code && code.data) {
        stopScanner();
        setAccessToken(code.data); 
        handleTokenSubmit(code.data);
        return;
      }
    }
    animationFrameRef.current = requestAnimationFrame(scanQRCode);
  };

  const stopScanner = () => {
    setIsScanning(false);
  };

  const handleDownload = async (record) => {
    try {
      const response = await axios.get(
        `/medical/download/${record.file_hash}/${accessToken}`,
        { responseType: 'blob' }
      );
      const url = window.URL.createObjectURL(new Blob([response.data]));
      const link = document.createElement('a');
      link.href = url;
      link.setAttribute('download', record.filename);
      document.body.appendChild(link);
      link.click();
      link.parentNode.removeChild(link);
    } catch (err) {
      setError('Failed to download file. Link may be expired.');
    }
  };

  const viewAnalysis = (record) => {
    setSelectedRecord(record);
    setActiveTab('foryou'); // Default to "For You" tab
  };

  // --- Helper to Render Health Tips ---
  const renderHealthTips = (tips) => {
      if (!tips || tips.length === 0) return null;
      // Handle if tips is a string or array
      const tipList = Array.isArray(tips) ? tips : [tips];
      
      return (
        <div className="bg-amber-50 dark:bg-amber-900/20 p-5 rounded-2xl border border-amber-100 dark:border-amber-800/50">
           <h4 className="font-bold text-amber-800 dark:text-amber-200 mb-3 flex items-center gap-2">
               <Lightbulb className="w-5 h-5" /> Health Tips
           </h4>
           <ul className="space-y-2">
               {tipList.map((tip, idx) => (
                   <li key={idx} className="flex gap-3 text-sm text-gray-700 dark:text-gray-300">
                       <div className="mt-1.5 w-1.5 h-1.5 rounded-full bg-amber-500 shrink-0" />
                       <span className="leading-relaxed">{tip}</span>
                   </li>
               ))}
           </ul>
        </div>
      );
  };

  return (
    <div className="max-w-4xl mx-auto space-y-6">
      {/* Access Method Selection */}
      {!records && (
        <div className="bg-white dark:bg-slate-800 border border-gray-200 dark:border-slate-700 rounded-3xl p-8 shadow-sm text-center transition-colors duration-300">
          <div className="mb-8">
             <div className="w-16 h-16 bg-blue-50 dark:bg-blue-900/20 text-blue-600 dark:text-blue-400 rounded-full flex items-center justify-center mx-auto mb-4">
                <QrCode className="w-8 h-8" />
             </div>
             <h2 className="text-2xl font-bold text-gray-900 dark:text-white">Medical Access Portal</h2>
             <p className="text-gray-500 dark:text-slate-400 text-sm mt-2">Scan patient's QR code or enter secure token</p>
          </div>

          <div className="max-w-md mx-auto space-y-6">
             {/* Scanner UI */}
             {isScanning ? (
                <div className="relative bg-black rounded-2xl overflow-hidden h-[300px] border-4 border-white dark:border-slate-600 shadow-xl flex flex-col justify-center bg-gray-900">
                   <video 
                     ref={videoRef} 
                     autoPlay 
                     playsInline 
                     muted 
                     className="w-full h-full object-cover" 
                   />
                   <canvas ref={canvasRef} className="hidden" />
                   
                   <div className="absolute inset-0 flex items-center justify-center pointer-events-none">
                      <div className="w-64 h-64 border-2 border-blue-400 rounded-lg opacity-70 relative">
                         <div className="absolute inset-x-0 top-0 h-0.5 bg-blue-500 animate-scan shadow-[0_0_10px_#3b82f6]"></div>
                      </div>
                   </div>

                   <button 
                     onClick={stopScanner} 
                     className="absolute bottom-6 left-1/2 -translate-x-1/2 bg-white/90 text-gray-900 px-6 py-2 rounded-full font-bold text-sm shadow-lg hover:bg-white transition-all"
                   >
                      Cancel Scan
                   </button>
                </div>
             ) : (
                <button 
                  onClick={startQRScanner} 
                  className="w-full py-4 bg-blue-600 hover:bg-blue-700 text-white rounded-xl font-bold text-lg shadow-lg shadow-blue-200/50 transition-all active:scale-95 flex items-center justify-center gap-2"
                >
                   <Camera className="w-6 h-6" /> Scan QR Code
                </button>
             )}

             <div className="relative">
                <div className="absolute inset-0 flex items-center"><div className="w-full border-t border-gray-200 dark:border-slate-700"></div></div>
                <div className="relative flex justify-center text-sm"><span className="px-2 bg-white dark:bg-slate-800 text-gray-400 dark:text-slate-500">or</span></div>
             </div>

             <div className="flex gap-2">
                <input 
                   type="text" 
                   value={accessToken}
                   onChange={(e) => setAccessToken(e.target.value)}
                   placeholder="Enter Token manually..."
                   className="flex-1 bg-gray-50 dark:bg-slate-900 border border-gray-200 dark:border-slate-700 rounded-xl px-4 text-gray-900 dark:text-white focus:ring-2 focus:ring-blue-500 outline-none"
                />
                <button 
                   onClick={() => handleTokenSubmit()}
                   disabled={isLoading || !accessToken}
                   className="px-6 bg-gray-900 dark:bg-slate-700 hover:bg-black dark:hover:bg-slate-600 text-white rounded-xl font-bold transition-colors disabled:opacity-50"
                >
                   {isLoading ? '...' : 'Go'}
                </button>
             </div>
          </div>

          {error && (
             <div className="mt-8 p-4 bg-red-50 dark:bg-red-900/20 text-red-600 dark:text-red-400 rounded-xl text-sm font-medium border border-red-100 dark:border-red-900/30 flex items-center justify-center gap-2">
                <AlertTriangle className="w-4 h-4" /> {error}
             </div>
          )}
        </div>
      )}

      {/* Records Display */}
      {records && (
        <div className="space-y-6 animate-in fade-in slide-in-from-bottom-4">
           {/* Header Card */}
           <div className="bg-green-50 dark:bg-green-900/20 border border-green-200 dark:border-green-900/30 rounded-2xl p-6 flex items-center justify-between shadow-sm">
              <div className="flex items-center gap-4">
                 <div className="p-3 bg-white dark:bg-slate-800 rounded-full text-green-600 dark:text-green-400 shadow-sm"><CheckCircle className="w-6 h-6" /></div>
                 <div>
                    <h3 className="font-bold text-green-900 dark:text-green-100 text-lg">Access Granted</h3>
                    <p className="text-green-700 dark:text-green-300 text-sm">Bundle: {records.bundle_name} • ID: {records.tourist_id}</p>
                 </div>
              </div>
              <button onClick={() => setRecords(null)} className="text-sm font-bold text-green-700 dark:text-green-300 hover:underline px-3 py-1.5 hover:bg-green-100 dark:hover:bg-green-900/40 rounded-lg transition-colors">
                Exit Access
              </button>
           </div>

           {/* List of Files */}
           <div className="bg-white dark:bg-slate-800 border border-gray-200 dark:border-slate-700 rounded-3xl overflow-hidden shadow-sm">
              <div className="p-6 bg-gray-50 dark:bg-slate-900/50 border-b border-gray-100 dark:border-slate-700">
                 <h3 className="font-bold text-gray-700 dark:text-slate-300 flex items-center gap-2">
                    <FileText className="w-5 h-5 text-gray-500 dark:text-slate-500" />
                    Available Documents
                 </h3>
              </div>
              <div className="p-6 grid gap-4">
                 {records.records?.map((rec, i) => (
                    <div key={i} className="flex flex-col md:flex-row items-start md:items-center justify-between p-4 border border-gray-100 dark:border-slate-700 rounded-xl hover:shadow-md transition-shadow bg-white dark:bg-slate-800">
                       <div className="flex items-center gap-4 mb-3 md:mb-0">
                          <div className="p-3 bg-blue-50 dark:bg-blue-900/20 text-blue-600 dark:text-blue-400 rounded-lg"><FileText className="w-6 h-6" /></div>
                          <div>
                             <h4 className="font-bold text-gray-900 dark:text-white mb-1">{rec.filename}</h4>
                             <div className="flex flex-wrap gap-3 text-xs text-gray-500 dark:text-slate-400 font-medium">
                                <span className="bg-gray-100 dark:bg-slate-700 px-2 py-0.5 rounded">{rec.record_type?.toUpperCase() || 'UNKNOWN'}</span>
                                {rec.has_analysis && (
                                  <div className="inline-flex items-center gap-1 text-purple-600 dark:text-purple-400 bg-purple-50 dark:bg-purple-900/20 px-2 py-0.5 rounded font-bold">
                                    <Activity className="w-3 h-3" /> AI Analyzed
                                  </div>
                                )}
                             </div>
                          </div>
                       </div>
                       <div className="flex gap-2 w-full md:w-auto">
                          {rec.fullAnalysis && (
                             <button 
                                onClick={() => viewAnalysis(rec)} 
                                className="flex-1 md:flex-none px-4 py-2 bg-purple-50 dark:bg-purple-900/20 text-purple-700 dark:text-purple-300 rounded-lg text-sm font-bold hover:bg-purple-100 dark:hover:bg-purple-900/40 transition-colors flex items-center justify-center gap-2"
                             >
                                <Activity className="w-4 h-4" /> Analysis
                             </button>
                          )}
                          <button 
                            onClick={() => handleDownload(rec)} 
                            className="flex-1 md:flex-none px-4 py-2 bg-blue-600 text-white rounded-lg text-sm font-bold hover:bg-blue-700 transition-colors shadow-sm flex items-center justify-center gap-2"
                          >
                             <Download className="w-4 h-4" /> Download
                          </button>
                       </div>
                    </div>
                 ))}
              </div>
           </div>
        </div>
      )}

      {/* COMPREHENSIVE AI ANALYSIS MODAL */}
      {selectedRecord && selectedRecord.fullAnalysis && (
        <div className="fixed inset-0 z-50 flex items-center justify-center p-4 bg-black/60 backdrop-blur-sm">
          <div className="bg-white dark:bg-slate-800 w-full max-w-5xl max-h-[90vh] rounded-3xl overflow-hidden shadow-2xl flex flex-col animate-in fade-in zoom-in-95 border border-gray-200 dark:border-slate-700">
            {/* Modal Header */}
            <div className="p-6 border-b border-gray-100 dark:border-slate-700 sticky top-0 bg-white dark:bg-slate-800 z-10 flex justify-between items-center">
               <div>
                  <h3 className="text-2xl font-bold text-gray-900 dark:text-white flex items-center gap-2">
                     <Activity className="w-6 h-6 text-purple-600" /> AI Medical Report
                  </h3>
                  <p className="text-sm text-gray-500 dark:text-slate-400 mt-1">Source: {selectedRecord.filename}</p>
               </div>
               <button onClick={() => setSelectedRecord(null)} className="p-2 hover:bg-gray-200 dark:hover:bg-slate-700 rounded-full transition-colors text-gray-500 dark:text-slate-400">
                  <XCircle className="w-6 h-6" />
               </button>
            </div>

            {/* Tab Navigation */}
            <div className="flex border-b border-gray-100 dark:border-slate-700 px-6 bg-gray-50/50 dark:bg-slate-900/50 sticky top-[80px] z-10">
               {[
                  { id: 'foryou', label: 'For You', icon: Heart },
                  { id: 'medical', label: 'Medical View', icon: Stethoscope },
                  { id: 'risks', label: 'Risks', icon: AlertOctagon }
               ].map(tab => (
                  <button
                     key={tab.id}
                     onClick={() => setActiveTab(tab.id)}
                     className={`flex items-center gap-2 px-6 py-4 text-sm font-bold border-b-2 transition-colors ${
                        activeTab === tab.id 
                           ? 'border-teal-500 text-teal-600 dark:text-teal-400' 
                           : 'border-transparent text-gray-500 dark:text-slate-400 hover:text-gray-700 dark:hover:text-slate-200'
                     }`}
                  >
                     <tab.icon className="w-4 h-4" /> {tab.label}
                  </button>
               ))}
            </div>

            {/* Modal Content */}
            <div className="p-8 overflow-y-auto bg-gray-50/30 dark:bg-slate-900/20 flex-1">
               
               {/* 1. FOR YOU TAB (Patient Centric) */}
               {activeTab === 'foryou' && (
                  <div className="space-y-6 animate-in fade-in slide-in-from-right-4 duration-300">
                     
                     {/* Overview */}
                     <div className="p-6 bg-gradient-to-br from-teal-50 to-emerald-50 dark:from-teal-900/20 dark:to-emerald-900/20 border border-teal-100 dark:border-teal-800/50 rounded-2xl">
                        <h4 className="text-teal-800 dark:text-teal-200 font-bold mb-3 flex items-center gap-2">
                           <Heart className="w-5 h-5" /> Overview
                        </h4>
                        <p className="text-gray-700 dark:text-slate-300 leading-relaxed text-lg">
                           {selectedRecord.fullAnalysis.patient_summary?.overview || selectedRecord.fullAnalysis.patient_summary?.simple_explanation || "No overview available."}
                        </p>
                     </div>

                     <div className="grid md:grid-cols-2 gap-6">
                        {/* Extracted Medications */}
                        <div className="bg-white dark:bg-slate-800 p-6 rounded-2xl border border-blue-100 dark:border-blue-900/30 shadow-sm">
                            <h4 className="text-blue-700 dark:text-blue-300 font-bold mb-4 flex items-center gap-2">
                                <Pill className="w-5 h-5" /> Medications
                            </h4>
                            {selectedRecord.fullAnalysis.extracted_data?.medications?.length > 0 ? (
                                <div className="space-y-3">
                                    {selectedRecord.fullAnalysis.extracted_data.medications.map((m, i) => (
                                        <div key={i} className="bg-blue-50 dark:bg-blue-900/10 p-3 rounded-xl flex justify-between items-center">
                                            <div>
                                                <p className="font-bold text-gray-800 dark:text-slate-200">{m.name}</p>
                                                <p className="text-xs text-blue-600 dark:text-blue-400">{m.dosage || 'Dosage N/A'} • {m.frequency || 'Freq N/A'}</p>
                                            </div>
                                            <div className="h-2 w-2 rounded-full bg-blue-500"></div>
                                        </div>
                                    ))}
                                </div>
                            ) : (
                                <p className="text-gray-500 italic text-sm">No medications detected.</p>
                            )}
                        </div>

                        {/* Health Tips */}
                        <div>
                             {renderHealthTips(selectedRecord.fullAnalysis.patient_summary?.health_tips)}
                             
                             {/* Allergies if any (Showing in 'For You' as well) */}
                             {selectedRecord.fullAnalysis.extracted_data?.allergies?.length > 0 && (
                                <div className="mt-6 p-5 bg-white dark:bg-slate-800 rounded-2xl border border-red-100 dark:border-red-900/30 shadow-sm">
                                    <h4 className="text-red-600 dark:text-red-400 font-bold mb-3 flex items-center gap-2">
                                        <AlertTriangle className="w-4 h-4" /> Allergies
                                    </h4>
                                    <div className="flex flex-wrap gap-2">
                                        {selectedRecord.fullAnalysis.extracted_data.allergies.map((a, i) => (
                                            <span key={i} className="bg-red-50 dark:bg-red-900/20 text-red-700 dark:text-red-300 px-3 py-1 rounded-lg text-sm font-medium border border-red-100 dark:border-red-800">
                                                {a.allergen} ({a.severity})
                                            </span>
                                        ))}
                                    </div>
                                </div>
                             )}
                        </div>
                     </div>
                  </div>
               )}

               {/* 2. MEDICAL VIEW TAB (Doctor Centric) */}
               {activeTab === 'medical' && (
                  <div className="space-y-6 animate-in fade-in slide-in-from-right-4 duration-300">
                     
                     <div className="grid md:grid-cols-2 gap-6">
                        {/* Diagnosis */}
                        <div className="bg-white dark:bg-slate-800 p-6 rounded-2xl border border-purple-100 dark:border-purple-900/30 shadow-sm">
                            <h4 className="text-purple-800 dark:text-purple-300 font-bold mb-2 uppercase text-xs tracking-wider">Primary Diagnosis</h4>
                            <p className="text-xl font-medium text-gray-900 dark:text-white leading-relaxed">
                                {selectedRecord.fullAnalysis.professional_analysis?.diagnosis || "No specific diagnosis extracted."}
                            </p>
                        </div>

                        {/* Extracted Conditions */}
                        <div className="bg-white dark:bg-slate-800 p-6 rounded-2xl border border-gray-200 dark:border-slate-700 shadow-sm">
                            <h4 className="text-gray-700 dark:text-slate-300 font-bold mb-3 uppercase text-xs tracking-wider">Identified Conditions</h4>
                            <div className="flex flex-wrap gap-2">
                                {selectedRecord.fullAnalysis.extracted_data?.conditions?.length > 0 ? (
                                    selectedRecord.fullAnalysis.extracted_data.conditions.map((c, i) => (
                                        <span key={i} className="bg-gray-100 dark:bg-slate-700 text-gray-800 dark:text-slate-200 px-3 py-1 rounded-full text-sm font-medium">
                                            {c}
                                        </span>
                                    ))
                                ) : <p className="text-gray-400 italic text-sm">None detected.</p>}
                            </div>
                        </div>
                     </div>

                     {/* Clinical Findings */}
                     <div className="bg-white dark:bg-slate-800 p-6 rounded-2xl border border-gray-200 dark:border-slate-700 shadow-sm">
                        <h4 className="text-gray-900 dark:text-white font-bold mb-4 flex items-center gap-2">
                            <ClipboardList className="w-5 h-5 text-purple-600" /> Clinical Findings
                        </h4>
                        <ul className="space-y-3">
                           {selectedRecord.fullAnalysis.professional_analysis?.findings?.map((finding, idx) => (
                              <li key={idx} className="flex gap-3 bg-gray-50 dark:bg-slate-700/30 p-3 rounded-lg border border-gray-100 dark:border-slate-700/50">
                                 <div className="mt-1.5 w-1.5 h-1.5 rounded-full bg-purple-500 shrink-0" />
                                 <span className="text-gray-700 dark:text-slate-300 text-sm leading-relaxed">{finding}</span>
                              </li>
                           )) || <p className="text-gray-500">No findings available.</p>}
                        </ul>
                     </div>

                     {/* Recommendations */}
                     {selectedRecord.fullAnalysis.professional_analysis?.recommendations && (
                        <div className="bg-blue-50 dark:bg-blue-900/10 p-6 rounded-2xl border border-blue-100 dark:border-blue-900/30">
                           <h4 className="text-blue-800 dark:text-blue-300 font-bold mb-3">Clinical Recommendations</h4>
                           <ul className="list-decimal list-inside space-y-2 text-gray-700 dark:text-slate-300">
                              {selectedRecord.fullAnalysis.professional_analysis.recommendations.map((rec, i) => (
                                 <li key={i} className="pl-2">{rec}</li>
                              ))}
                           </ul>
                        </div>
                     )}
                  </div>
               )}

               {/* 3. RISKS TAB */}
               {activeTab === 'risks' && (
                  <div className="space-y-6 animate-in fade-in slide-in-from-right-4 duration-300">
                     <div className="bg-white dark:bg-slate-800 p-6 rounded-2xl border border-red-100 dark:border-red-900/30 shadow-sm">
                        <h4 className="text-red-700 dark:text-red-400 font-bold mb-4 flex items-center gap-2">
                            <AlertOctagon className="w-5 h-5" /> Known Contraindications
                        </h4>
                        {selectedRecord.fullAnalysis.medication_effects?.contraindications?.length > 0 ? (
                           <ul className="list-disc list-inside space-y-2 text-gray-700 dark:text-slate-300">
                              {selectedRecord.fullAnalysis.medication_effects.contraindications.map((c, i) => (
                                 <li key={i} className="pl-1">{c}</li>
                              ))}
                           </ul>
                        ) : <p className="text-gray-500 italic text-sm">None detected.</p>}
                     </div>

                     <div className="bg-white dark:bg-slate-800 p-6 rounded-2xl border border-amber-100 dark:border-amber-900/30 shadow-sm">
                        <h4 className="text-amber-700 dark:text-amber-400 font-bold mb-4 flex items-center gap-2">
                            <Activity className="w-5 h-5" /> Drug Interactions
                        </h4>
                        {selectedRecord.fullAnalysis.medication_effects?.drug_interactions?.length > 0 ? (
                           <ul className="list-disc list-inside space-y-2 text-gray-700 dark:text-slate-300">
                              {selectedRecord.fullAnalysis.medication_effects.drug_interactions.map((d, i) => (
                                 <li key={i} className="pl-1">{d}</li>
                              ))}
                           </ul>
                        ) : <p className="text-gray-500 italic text-sm">None detected.</p>}
                     </div>
                  </div>
               )}

            </div>
          </div>
        </div>
      )}

      <style>{`
        @keyframes scan {
          0% { top: 0; }
          50% { top: 100%; }
          100% { top: 0; }
        }
        .animate-scan {
          animation: scan 2s ease-in-out infinite;
        }
      `}</style>
    </div>
  );
};