import requests
import time
import os
import uuid
import json
from eth_account import Account
from eth_account.messages import encode_defunct

# --- Configuration ---
BASE_URL = "http://127.0.0.1:8000"
TEST_MOBILE_1 = "+917891084191"  # Replace with your number
TEST_MOBILE_2 = "+917387652057"  # Replace with a different number

# --- Rich Logging Helper (No changes needed here) ---
class Log:
    @staticmethod
    def _print(color, level, message):
        print(f"{color}[{level.upper():<7}] {message}\033[0m")

    @staticmethod
    def info(message): Log._print("\033[94m", "info", message)
    @staticmethod
    def success(message): Log._print("\033[92m", "success", message)
    @staticmethod
    def warn(message): Log._print("\033[93m", "warn", message)
    @staticmethod
    def error(message): Log._print("\033[91m", "error", message)
    @staticmethod
    def step(message):
        print("\n" + "=" * 70)
        print(f"STEP: {message}")
        print("=" * 70)

# --- Base API Client (No changes needed here) ---
class BaseClient:
    def __init__(self):
        self.session = requests.Session()
        self.jwt_token = None

    def _request(self, method, endpoint, expected_status, name="System", **kwargs):
        headers = {}
        if self.jwt_token:
            headers["Authorization"] = f"Bearer {self.jwt_token}"
        
        url = f"{BASE_URL}{endpoint}"
        Log.info(f"-> {method.upper()} {url} (as {name})")
        if 'json' in kwargs:
            Log.info(f"   Payload: {json.dumps(kwargs['json'])}")

        try:
            response = self.session.request(method, url, headers=headers, **kwargs)
            if response.status_code != expected_status:
                Log.error(f"<- Expected status {expected_status}, got {response.status_code}")
                Log.error(f"   Response: {response.text}")
                return None
            
            Log.success(f"<- Status {response.status_code} OK")
            return response.json()
        except requests.exceptions.RequestException as e:
            Log.error(f"Request failed: {e}")
            return None
            
# --- REVISED TouristClient & AuthorityClient ---

class TouristClient(BaseClient):
    def __init__(self, mobile, name):
        super().__init__()
        self.mobile = mobile
        self.name = name
        self.dtid = None
        self.fcm_token = f"test_fcm_token_{uuid.uuid4().hex}"

    def register(self):
        send_resp = self._request("post", "/auth/send-otp", 200, self.name, json={"mobile_number": self.mobile, "purpose": "REGISTRATION"})
        if not send_resp:
            Log.error(f"send-otp failed for {self.name} during registration.")
            return False

        otp = input(f"Enter the OTP sent to {self.mobile} for {self.name}: ")
        reg_data = {
            "mobile_number": self.mobile, "otp": otp, "fcm_token": self.fcm_token,
            "registration_data": {
                "name": self.name, "email": f"{self.name.lower().replace(' ', '')}@test.com", "nationality": "India",
                "consent": {"location_tracking": True, "share_with_police": True}
            }
        }
        response = self._request("post", "/auth/register", 200, self.name, json=reg_data)
        if response and response.get("access_token"):
            self.jwt_token = response.get("access_token")
            self.dtid = response.get("token_id")
            return True
        return False


    def login(self):
        send_resp = self._request("post", "/auth/send-otp", 200, self.name, json={"mobile_number": self.mobile, "purpose": "LOGIN"})
        if not send_resp:
            Log.warn(f"send-otp failed for {self.name} when attempting login.")
            return False

        otp = input(f"Enter the OTP sent to {self.mobile} for {self.name}: ")
        login_data = {"mobile_number": self.mobile, "otp": otp, "purpose": "LOGIN"}
        response = self._request("post", "/auth/login", 200, self.name, json=login_data)
        if response and response.get("access_token"):
            self.jwt_token = response.get("access_token")
            self.dtid = response.get("token_id")
            return True
        return False
    
    def create_group(self, group_name):
        # FIX: Added self.name argument
        return self._request("post", "/groups", 201, self.name, json={"name": group_name, "settings": {"auto_share_sos": True}})

    def generate_invite(self, group_id):
        # FIX: Added self.name argument
        return self._request("post", f"/groups/{group_id}/invites", 200, self.name)
        
    def accept_invite(self, token):
        # FIX: Added self.name argument
        return self._request("post", "/groups/invites/accept", 200, self.name, json={"invite_token": token})
        
    def trigger_sos(self, lat, lon):
        # FIX: Added self.name argument
        return self._request("post", "/alerts/sos", 200, self.name, json={"latitude": lat, "longitude": lon})
        
    def acknowledge_alert(self, alert_id, status_str):
        # FIX: Added self.name argument
        return self._request("post", f"/alerts/{alert_id}/acknowledge", 200, self.name, json={"status": status_str})
        
    def update_location(self, session_id):
        # FIX: Added self.name argument
        return self._request("post", "/tracking/location/update", 200, self.name, json={"session_id": session_id, "lat": 26.9125, "lon": 75.7874})


class AuthorityClient(BaseClient):
    def __init__(self, name, role):
        super().__init__()
        Account.enable_unaudited_hdwallet_features()
        self.account = Account.create()
        self.name = name
        self.role = role

    def _sign_message(self, message):
        signed_message = self.account.sign_message(encode_defunct(text=message))
        return signed_message.signature.hex()

    def register_self(self):
        payload = {"eth_address": self.account.address, "name": self.name, "role": self.role}
        return self._request("post", "/access/authorities/register", 200, self.name, json=payload)

    def login(self):
        timestamp = str(int(time.time()))
        message = f"Login:{timestamp}"
        signature = self._sign_message(message)
        payload = {"signer_address": self.account.address, "message": message, "signature": signature}
        response = self._request("post", "/auth/authority/login", 200, self.name, json=payload)
        if response:
            self.jwt_token = response.get("access_token")
        return self

    def request_data(self, tourist_dtid: str, fields: list, expect_success=True):
        timestamp = str(int(time.time()))
        message = f"Access:{tourist_dtid}:{timestamp}"
        signature = self._sign_message(message)
        payload = {
            "token_id": tourist_dtid, "fields": fields, "signer_address": self.account.address,
            "message": message, "signature": signature
        }
        expected_status = 200 if expect_success else 403
        return self._request("post", "/access/request", expected_status, self.name, json=payload)

    def get_access_logs(self, tourist_dtid: str):
        return self._request("get", f"/access/logs/{tourist_dtid}", 200, self.name)

# --- Main Test Execution ---
def run_tests():
    Log.step("Initializing Test Clients")
    tourist_1 = TouristClient(TEST_MOBILE_1, "Priya")
    tourist_2 = TouristClient(TEST_MOBILE_2, "Raj")
    police = AuthorityClient("Jaipur Police", "POLICE")

    # --- User Setup: A more robust way to handle login/registration ---
    Log.step("Setting up Tourist 1 (Priya)")
    if not tourist_1.login():
        Log.warn(f"Login failed for Priya. Attempting registration.")
        if not tourist_1.register():
            Log.error("FATAL: Could not register Priya. Aborting test.")
            return # Stop the test if we can't even get the first user ready
    else:
        Log.success("Priya logged in successfully.")
    
    Log.step("Setting up Tourist 2 (Raj)")
    if not tourist_2.login():
        Log.warn(f"Login failed for Raj. Attempting registration.")
        if not tourist_2.register():
            Log.error("FATAL: Could not register Raj. Aborting test.")
            return # Stop the test if the second user fails
    else:
        Log.success("Raj logged in successfully.")

    # --- Main Test Workflow ---
    Log.step("Group Creation and Invitation Workflow")
    group = tourist_1.create_group("Jaipur Explorers")
    if not group:
        Log.error("FATAL: Group creation failed. Aborting test.")
        return
    
    invite = tourist_1.generate_invite(group['group_id'])
    if not invite:
        Log.error("FATAL: Invite generation failed. Aborting test.")
        return
    
    # Check if Raj is already in the group from a previous run
    members_before_join = tourist_1._request("get", f"/groups/{group['group_id']}/members", 200, tourist_1.name)
    is_raj_member = any(member['name'] == 'Raj' for member in members_before_join)
    
    if not is_raj_member:
        if not tourist_2.accept_invite(invite['invite_token']):
            Log.error("FATAL: Could not accept invite. Aborting test.")
            return
    else:
        Log.warn("Raj is already a member of the group, skipping invite acceptance.")

    Log.step("Authority Registration and Login Workflow")
    if not police.register_self() or not police.login():
        Log.error("FATAL: Authority setup failed. Aborting test.")
        return
    
    Log.step("Authority Data Access Workflow")
    data_request = police.request_data(tourist_1.dtid, ["name", "nationality"])
    if not (data_request and data_request['data']['name'] == "Priya"):
        Log.error("FATAL: Authority data request failed. Aborting test.")
        return
    
    Log.step("Full Emergency SOS Workflow")
    sos_alert = tourist_1.trigger_sos(lat=26.9124, lon=75.7873)
    if not (sos_alert and sos_alert['alert_id']):
        Log.error("FATAL: SOS trigger failed. Aborting test.")
        return
    alert_id = sos_alert['alert_id']
    
    tourist_1.update_location(sos_alert['live_session_id'])
    
    Log.info("Checking access logs for audit trail")
    logs = police.get_access_logs(tourist_1.dtid)
    if not (logs and len(logs['logs']) > 0 and logs['logs'][0]['accessor_address'].lower() == police.account.address.lower()):
        Log.error("FATAL: Access log verification failed. Aborting test.")
        return
    
    Log.info("Tourist acknowledges the alert")
    ack = tourist_1.acknowledge_alert(alert_id, "ACKNOWLEDGED")
    if not (ack and ack['new_status'] == "ACKNOWLEDGED"):
        Log.error("FATAL: Acknowledge alert failed. Aborting test.")
        return
    
    Log.step("All tests completed successfully! ✅")
    
if __name__ == "__main__":
    try:
        run_tests()
    except AssertionError as e:
        Log.error(f"TEST FAILED: {e}")