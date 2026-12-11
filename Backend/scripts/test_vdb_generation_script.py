# test_vdb_generation.py
"""
Test script to verify VDB generation works on Windows
Run this to test the subprocess fix
"""

import asyncio
import platform
import sys

# Set event loop policy for Windows
if platform.system() == 'Windows':
    asyncio.set_event_loop_policy(asyncio.WindowsSelectorEventLoopPolicy())
    print("✅ Windows event loop policy set")

import requests
import json
import time

BASE_URL = "http://localhost:8000"  # Update if different

def test_vdb_generation():
    """Test complete VDB generation workflow"""
    
    print("=" * 60)
    print("VDB GENERATION TEST")
    print("=" * 60)
    
    # Step 1: Start generation
    print("\n1️⃣ Starting VDB generation...")
    
    start_data = {
        "city_name": "Pune",  # Update with your KB
        "model_id": "embeddinggemma_2048_mixed"
    }
    
    try:
        response = requests.post(
            f"{BASE_URL}/vdb-generation/generate",
            json=start_data,
            timeout=30
        )
        
        if response.status_code != 200:
            print(f"❌ Failed to start: {response.status_code}")
            print(f"   Response: {response.text}")
            return
        
        result = response.json()
        job_id = result["job_id"]
        print(f"✅ Job created: {job_id}")
        
    except Exception as e:
        print(f"❌ Error starting generation: {e}")
        return
    
    # Step 2: Stream progress
    print(f"\n2️⃣ Streaming progress...")
    
    try:
        stream_url = f"{BASE_URL}/vdb-generation/stream/{job_id}"
        
        with requests.get(stream_url, stream=True, timeout=1800) as r:
            if r.status_code != 200:
                print(f"❌ Stream failed: {r.status_code}")
                return
            
            buffer = ""
            
            for chunk in r.iter_content(chunk_size=1024, decode_unicode=True):
                if not chunk:
                    continue
                
                buffer += chunk
                
                # Process SSE events
                events = buffer.split('\n\n')
                buffer = events.pop()  # Keep incomplete event
                
                for event in events:
                    if not event.strip():
                        continue
                    
                    lines = event.split('\n')
                    for line in lines:
                        if line.startswith('data: '):
                            data_str = line[6:]
                            
                            try:
                                data = json.loads(data_str)
                                
                                if 'heartbeat' in data:
                                    print("💓 Heartbeat")
                                    continue
                                
                                progress = data.get('progress', 0.0)
                                message = data.get('message', '')
                                
                                print(f"📊 {int(progress * 100)}% - {message}")
                                
                                if data.get('db_path'):
                                    print(f"\n✅ COMPLETE! DB: {data['db_path']}")
                                    return
                                
                                if data.get('error'):
                                    print(f"\n❌ ERROR: {data['error']}")
                                    return
                                
                            except json.JSONDecodeError as e:
                                print(f"⚠️ JSON parse error: {e}")
                                print(f"   Data: {data_str}")
    
    except Exception as e:
        print(f"❌ Stream error: {e}")
        
        # Try polling status as fallback
        print(f"\n3️⃣ Falling back to polling...")
        
        for i in range(60):  # Poll for 5 minutes
            try:
                response = requests.get(
                    f"{BASE_URL}/vdb-generation/status/{job_id}",
                    timeout=10
                )
                
                if response.status_code == 200:
                    status = response.json()
                    
                    print(f"📊 {int(status['progress'] * 100)}% - {status['message']}")
                    
                    if status['status'] == 'completed':
                        print(f"\n✅ COMPLETE! DB: {status['db_path']}")
                        return
                    
                    if status['status'] == 'failed':
                        print(f"\n❌ FAILED: {status['error']}")
                        return
                
            except Exception as poll_err:
                print(f"⚠️ Poll error: {poll_err}")
            
            time.sleep(5)

if __name__ == "__main__":
    print("🚀 Starting VDB generation test...")
    print(f"   Base URL: {BASE_URL}")
    print(f"   Platform: {platform.system()}")
    
    test_vdb_generation()
    
    print("\n" + "=" * 60)
    print("TEST COMPLETE")
    print("=" * 60)