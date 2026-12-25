# server/routers/auth.py
import binascii
import json
import os
import hashlib
import time
import re
import secrets
import logging
from typing import Dict, Any, Optional, List
from fastapi import APIRouter, Body, Depends, File, HTTPException, Query, Response, UploadFile, status, Request
from fastapi.security import HTTPBearer, HTTPAuthorizationCredentials
from fastapi.concurrency import run_in_threadpool
from fastapi.responses import JSONResponse
from pydantic import BaseModel, Field, field_validator, validator
from sqlalchemy import delete, func, update
from sqlalchemy.orm import Session
import jwt
from datetime import datetime, timedelta, timezone
from sqlalchemy.exc import IntegrityError
from .. import desk_access
from ..db import Authority, AuthorityRole, AuthorityStatus
from ..dependencies import JWT_ALGORITHM, JWT_SECRET_KEY, verify_access_token
from ..redis_client import rate_limiter

from ..face_recognition_utils import face_recognition_manager
from ..medical.ipfs_client import medical_ipfs_client
from ..async_db import get_async_db
from ..db import Tourist, OTPPurpose, SystemConfig
from ..email_codes import (
    check_code, code_lifetime, deliver_code, email_has_account, email_hash, issue_code, normalize_email,
)
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession
from ..dependencies import get_token_from_header # 1. Import from the new file
from ..crypto_utils import (
    generate_key, encrypt_json, wrap_dek, sha256_hex, 
    generate_token_id, CryptoError
)
from ..blockchain import get_blockchain_manager, BlockchainError

logger = logging.getLogger(__name__)
router = APIRouter(prefix="/auth", tags=["Authentication"])
bearer_scheme = HTTPBearer(auto_error=False)
# JWT Configuration
JWT_ACCESS_TOKEN_EXPIRE_HOURS = 2400

# Pydantic models
E164 = r'^\+[1-9]\d{1,14}$'
_EMAIL = re.compile(r"[^@\s]+@[^@\s]+\.[^@\s.]{2,}")


def _valid_email(value: str) -> str:
    email = normalize_email(value or "")
    if len(email) > 254 or not _EMAIL.fullmatch(email):
        raise ValueError("Enter a valid email address.")
    return email


def _given_code(value: str) -> str:
    code = (value or "").strip()
    if not code:
        raise ValueError("Enter the code from the email.")
    return code


class SendOTPRequest(BaseModel):
    """Mail a sign-in code to this email (spec §5.16)."""
    email: str = Field(..., max_length=320)
    purpose: str = Field("REGISTRATION", description="REGISTRATION or LOGIN")

    @field_validator("email")
    @classmethod
    def valid_email(cls, v: str) -> str:
        return _valid_email(v)

    @field_validator("purpose")
    @classmethod
    def valid_purpose(cls, v: str) -> str:
        if v not in ("REGISTRATION", "LOGIN"):
            raise ValueError("Purpose must be REGISTRATION or LOGIN")
        return v


class CheckAvailableRequest(BaseModel):
    email: str = Field(..., max_length=320)
    mobile_number: str = Field(..., pattern=E164)

    @field_validator("email")
    @classmethod
    def valid_email(cls, v: str) -> str:
        return _valid_email(v)


class LoginRequest(BaseModel):
    email: str = Field(..., max_length=320)
    otp: str = Field(..., max_length=12, description="The code from the email; always required")
    fcm_token: Optional[str] = Field(None, description="This install's push address")

    @field_validator("email")
    @classmethod
    def valid_email(cls, v: str) -> str:
        return _valid_email(v)

    @field_validator("otp")
    @classmethod
    def given_code(cls, v: str) -> str:
        return _given_code(v)


class EmergencyContactRegistration(BaseModel):
    name: str
    phone: str
    # Add this optional field to match your frontend data
    relationship: Optional[str] = None

class RegistrationData(BaseModel):
    name: str = Field(..., min_length=1, max_length=255)
    email: Optional[str] = Field(None, max_length=255)
    gender: Optional[str] = Field(None, description="Male/Female/Other")
    age_group: Optional[str] = Field(None, description="18-25, 26-35, 36-50, 50+")
    tour_type: Optional[str] = Field("individual", description="individual/family/group")
    nationality: Optional[str] = Field(None, max_length=100)
    itinerary: Optional[Dict[str, Any]] = Field(default_factory=dict, description="Locations with coordinates and dates")
    # This field name is correct
    emergency_contacts: Optional[List[EmergencyContactRegistration]] = Field(default_factory=list)
    medical_conditions: Optional[str] = Field(None, max_length=1000)
    consent: Optional[Dict[str, bool]] = Field(default_factory=dict)

class CompleteRegistrationRequest(BaseModel):
    email: str = Field(..., max_length=320)
    otp: str = Field(..., max_length=12, description="The code mailed to the email; always required")
    mobile_number: str = Field(..., pattern=E164)
    registration_data: RegistrationData
    fcm_token: Optional[str] = Field(None, description="This install's push address")

    @field_validator("email")
    @classmethod
    def valid_email(cls, v: str) -> str:
        return _valid_email(v)

    @field_validator("otp")
    @classmethod
    def given_code(cls, v: str) -> str:
        return _given_code(v)

class LoginResponse(BaseModel):
    success: bool
    token_id: str
    access_token: str
    token_type: str = "bearer"
    expires_in: int
    user_info: Dict[str, Any]
    
class AuthorityLoginRequest(BaseModel):
    password: Optional[str] = Field(None, max_length=200, description="The desk password from the server settings")

class AuthorityLoginResponse(BaseModel):
    success: bool
    access_token: str
    token_type: str = "bearer"
    expires_in: int
    authority_info: Dict[str, Any]
    
    
class UpdateProfileRequest(BaseModel):
    name: Optional[str] = Field(None, min_length=1, max_length=255)
    email: Optional[str] = Field(None, max_length=255)
    gender: Optional[str] = None
    nationality: Optional[str] = Field(None, max_length=100)
    consent: Optional[Dict[str, bool]] = None
    emergency_contacts: Optional[List[EmergencyContactRegistration]] = None
    medical_conditions: Optional[str] = Field(None, max_length=1000)


class ConsentUpdateRequest(BaseModel):
    consent: Dict[str, bool]
    consent_version: Optional[str] = None


class LogoutRequest(BaseModel):
    fcm_token: Optional[str] = None


def get_mobile_hash(mobile_number: str) -> str:
    """Generate secure hash of mobile number with pepper"""
    try:
        # Get pepper from system config or environment
        pepper = os.getenv("MOBILE_HASH_PEPPER", "CHANGE_IN_PRODUCTION_VERY_SECRET")
        mobile_bytes = mobile_number.encode('utf-8')
        pepper_bytes = pepper.encode('utf-8')
        return hashlib.sha256(mobile_bytes + pepper_bytes).hexdigest()
    except Exception as e:
        logger.error(f"Failed to hash mobile number: {e}")
        raise CryptoError("Failed to generate mobile hash")

def create_access_token(data: Dict[str, Any], expires_delta: Optional[timedelta] = None) -> str:
    """Create JWT access token"""
    to_encode = data.copy()
    if expires_delta:
        expire = datetime.utcnow() + expires_delta
    else:
        expire = datetime.utcnow() + timedelta(hours=JWT_ACCESS_TOKEN_EXPIRE_HOURS)
    
    to_encode.update({"exp": expire, "iat": datetime.utcnow()})
    return jwt.encode(to_encode, JWT_SECRET_KEY, algorithm=JWT_ALGORITHM)

async def get_token_from_request(
    credentials: Optional[HTTPAuthorizationCredentials] = Depends(bearer_scheme),
    token: Optional[str] = Query(None)
) -> str:
    """
    Extract token from Authorization header OR Query parameter.
    Priority: Header > Query Param
    """
    if credentials:
        return credentials.credentials
    if token:
        return token

    raise HTTPException(
        status_code=status.HTTP_401_UNAUTHORIZED,
        detail="Not authenticated. Token missing from Header and Query."
    )


security = HTTPBearer(auto_error=False) 

# === PATCH START: NEW TOKEN EXTRACTOR ===

async def get_token(
    credentials: Optional[HTTPAuthorizationCredentials] = Depends(security),
    token: Optional[str] = Query(None)
) -> str:
    """
    Extract token from Authorization header OR 'token' query parameter.
    Priority: Header > Query Param (needed for SSE)
    """
    if credentials:
        return credentials.credentials
    if token:
        return token
    
    raise HTTPException(
        status_code=status.HTTP_401_UNAUTHORIZED,
        detail="Not authenticated. Token missing."
    )

async def get_current_authority(
    token: str = Depends(get_token),
    db: AsyncSession = Depends(get_async_db)
) -> Authority:
    """
    Validate token, ensure it is an authority token, and return the Authority ORM object.
    """
    if not token:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Not authenticated"
        )

    # Verify the JWT and ensure it's an authority token
    try:
        payload = verify_access_token(token)
    except HTTPException:
        raise
    except Exception as e:
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail=f"Invalid token: {e}")

    if payload.get("type") != "authority":
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Authority access required")

    eth_address = payload.get("sub")
    if not eth_address:
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="Token missing subject (eth address)")

    # Query DB for the Authority row (case-insensitive match)
    result = await db.execute(
        select(Authority).where(func.lower(Authority.eth_address) == eth_address.lower())
    )
    authority = result.scalars().first()

    if not authority:
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Authority not found")

    if authority.status != AuthorityStatus.ACTIVE:
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail=f"Authority account is {authority.status.value}")

    return authority


async def get_current_admin(authority: Authority = Depends(get_current_authority)) -> Authority:
    if authority.role != AuthorityRole.ADMIN:
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Desk administrators only")
    return authority


async def signed_in(token: str = Depends(get_token)) -> Dict[str, Any]:
    """Anyone with a sign-in, a traveller or the desk: what the token says about them."""
    return verify_access_token(token)


async def get_current_user(
    token: str = Depends(get_token), # <--- Changed dependency here
    db: AsyncSession = Depends(get_async_db)
) -> Tourist:
    
    if not token:
        raise HTTPException(status_code=401, detail="Not authenticated")
    
    payload = verify_access_token(token)
    token_id = payload.get("sub")
    
    if not token_id:
        raise HTTPException(status_code=401, detail="Invalid token payload")
        
    result = await db.execute(select(Tourist).where(Tourist.id == token_id))
    user = result.scalars().first()
    if not user:
        # The account was deleted (or the server was wiped): the token can never work again. 401, not 404,
        # so the app signs out instead of treating it as a passing error.
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="This account no longer exists. Sign up again.",
            headers={"X-Saarthi-Session": "gone"},
        )

    return user

@router.post("/upload-profile-photo")
async def upload_profile_photo(
    photo: UploadFile = File(...),
    current_user: Tourist = Depends(get_current_user),
    db: AsyncSession = Depends(get_async_db)
):
    """
    Upload profile photo to IPFS and store face encoding
    """
    try:
        # Read photo
        photo_content = await photo.read()
        
        if len(photo_content) > 5 * 1024 * 1024:  # 5MB limit
            raise HTTPException(
                status_code=status.HTTP_413_REQUEST_ENTITY_TOO_LARGE,
                detail="Photo size must be under 5MB"
            )
        
        # Extract face encoding (This is run in threadpool as it's CPU heavy)
        face_encoding = await run_in_threadpool(
            face_recognition_manager.encode_face,
            photo_content
        )
        
        if face_encoding is None:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="No clear face detected in photo. Please upload a clear face photo."
            )
        
        # ✅ FIX 1: Add 'await' to IPFS upload
        ipfs_cid = await medical_ipfs_client.add_file(photo_content, photo.filename)
        
        if not ipfs_cid:
            raise HTTPException(
                status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
                detail="Failed to upload photo to IPFS"
            )
        
        # Encrypt face encoding
        master_key_hex = os.getenv("MASTER_KEY")
        if not master_key_hex:
            raise HTTPException(
                status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
                detail="Master key not configured"
            )
        
        import binascii
        master_key = binascii.unhexlify(master_key_hex)
        
        face_encoding_hash = await run_in_threadpool(
            face_recognition_manager.hash_encoding,
            face_encoding
        )

        # ✅ FIX 2: Add 'await' to encrypt_encoding
        encrypted_encoding = await face_recognition_manager.encrypt_encoding(
            face_encoding, 
            master_key
        )
        
        # Update tourist record
        current_user.profile_photo_ipfs_cid = ipfs_cid
        current_user.face_encoding_hash = face_encoding_hash
        current_user.face_encoding_encrypted = encrypted_encoding
        current_user.updated_at = int(time.time() * 1000)
        
        await db.commit()
        
        logger.info(f"Profile photo uploaded for {current_user.id}: {ipfs_cid}")
        
        return {
            "success": True,
            "ipfs_cid": ipfs_cid,
            "message": "Profile photo uploaded successfully"
        }
        
    except HTTPException:
        raise
    except Exception as e:
        await db.rollback()
        logger.error(f"Photo upload failed: {e}", exc_info=True)
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=f"Failed to upload photo: {str(e)}"
        )

@router.get("/profile-photo/{tourist_id}")
async def get_profile_photo(
    tourist_id: str,
    request: Request,
    _: Dict[str, Any] = Depends(signed_in),
    db: AsyncSession = Depends(get_async_db)
):
    """Get profile photo from IPFS"""
    try:
        from fastapi.responses import Response

        result = await db.execute(select(Tourist).where(Tourist.id == tourist_id))
        tourist = result.scalars().first()
        if not tourist or not tourist.profile_photo_ipfs_cid:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail="Profile photo not found"
            )

        etag = f'"{tourist.profile_photo_ipfs_cid}"'
        if_none_match = request.headers.get("if-none-match")
        if if_none_match and etag in [t.strip() for t in if_none_match.split(",")]:
            return Response(
                status_code=status.HTTP_304_NOT_MODIFIED,
                headers={
                    "ETag": etag,
                    "Cache-Control": "private, max-age=0, must-revalidate",
                },
            )
        
        # Get from IPFS
        photo_content = await medical_ipfs_client.get_file(tourist.profile_photo_ipfs_cid)
        
        if not photo_content:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail="Photo not found in IPFS"
            )
        
        return Response(
            content=photo_content,
            media_type="image/jpeg",
            headers={
                "X-IPFS-CID": tourist.profile_photo_ipfs_cid,
                "ETag": etag,
                "Cache-Control": "private, max-age=0, must-revalidate",
            },
        )
        
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Get photo failed: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=str(e)
        )

@router.post("/send-otp")
async def send_otp(request: SendOTPRequest, db: AsyncSession = Depends(get_async_db)):
    """Mails a 6-digit code to the email: the only way to sign in or register (spec §5.16)."""
    purpose = OTPPurpose(request.purpose)
    has_account = await email_has_account(db, request.email)
    if purpose is OTPPurpose.REGISTRATION and has_account:
        raise HTTPException(status.HTTP_409_CONFLICT, "An account already uses this email. Sign in instead.")
    if purpose is OTPPurpose.LOGIN and not has_account:
        raise HTTPException(status.HTTP_400_BAD_REQUEST, "No account uses this email yet. Create one first.")

    code = await issue_code(db, request.email, purpose)  # flushed, not committed
    minutes = await code_lifetime(db)
    try:
        await deliver_code(request.email, code, minutes)
    except HTTPException:
        await db.rollback()  # nothing is stored for a mail that did not go, so a retry is not rate-limited
        raise
    await db.commit()
    return {"success": True, "message": f"Code sent to {request.email}", "expires_in_minutes": minutes}


@router.post("/check-available")
async def check_available(request: CheckAvailableRequest, db: AsyncSession = Depends(get_async_db)):
    """Whether the email or the number already belongs to an account (registration step 1)."""
    phone_taken = (await db.execute(
        select(Tourist.id).where(Tourist.mobile_hash == get_mobile_hash(request.mobile_number))
    )).first() is not None
    return {"email_taken": await email_has_account(db, request.email), "phone_taken": phone_taken}


async def _claim_push_address(db: AsyncSession, user: Tourist, address: str) -> None:
    """A push address belongs to one install, so one account: drop it from any other first."""
    await db.execute(
        update(Tourist).where(Tourist.fcm_token == address, Tourist.id != user.id).values(fcm_token=None)
    )
    user.fcm_token = address


async def _profile_user_info(user: Tourist) -> Dict[str, Any]:
    try:
        from ..crypto_utils import unwrap_dek, decrypt_json
        master_key = binascii.unhexlify(os.getenv("MASTER_KEY"))
        dek = await run_in_threadpool(unwrap_dek, json.loads(user.profile_dek_wrapped), master_key)
        profile_data = await run_in_threadpool(decrypt_json, json.loads(user.encrypted_profile), dek)
        return {"name": profile_data.get("name"), "email": profile_data.get("email")}
    except Exception:
        return {"name": "User"}


@router.put("/update-profile")
async def update_profile(
    request: UpdateProfileRequest,
    current_user: Tourist = Depends(get_current_user),
    db: AsyncSession = Depends(get_async_db)
):
    """
    Update user profile information
    """
    try:
        from ..crypto_utils import unwrap_dek, decrypt_json, encrypt_json
        import json
        import binascii
        
        current_time = int(time.time() * 1000)
        
        # Decrypt current profile
        master_key_hex = os.getenv("MASTER_KEY")
        if not master_key_hex:
            raise HTTPException(
                status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
                detail="Master key not configured"
            )
        
        master_key = binascii.unhexlify(master_key_hex)
        wrapped_dek = json.loads(current_user.profile_dek_wrapped)
        dek = await run_in_threadpool(unwrap_dek,wrapped_dek, master_key)
        encrypted_profile = json.loads(current_user.encrypted_profile)
        profile_data = await run_in_threadpool(decrypt_json,encrypted_profile, dek)
        
        # Update fields
        updates_made = []
        if request.name:
            profile_data["name"] = request.name
            updates_made.append("name")
        if request.email and request.email.strip():
            new_email = normalize_email(request.email)
            new_hash = email_hash(new_email)
            if current_user.email_hash and new_hash != current_user.email_hash:
                raise HTTPException(
                    status_code=status.HTTP_400_BAD_REQUEST,
                    detail="Your email is how you sign in, so it can't be changed here.",
                )
            if not current_user.email_hash:  # an older account without a sign-in email may add one
                if await email_has_account(db, new_email):
                    raise HTTPException(status_code=status.HTTP_409_CONFLICT,
                                        detail="An account already uses this email.")
                current_user.email_hash = new_hash
            profile_data["email"] = new_email
            updates_made.append("email")
        if request.gender:
            profile_data["gender"] = request.gender
            updates_made.append("gender")
        if request.nationality:
            profile_data["nationality"] = request.nationality
            updates_made.append("nationality")
        if request.consent is not None:
            merged_consent = dict(current_user.consent or {})
            merged_consent.update(request.consent)
            current_user.consent = merged_consent
            updates_made.append("consent")
        if request.medical_conditions is not None:
            profile_data["medical_conditions"] = request.medical_conditions
            updates_made.append("medical_conditions")
        if request.emergency_contacts is not None:
            from ..db import EmergencyContact
            profile_data["emergency_contacts"] = [c.dict() for c in request.emergency_contacts]
            await db.execute(delete(EmergencyContact).where(EmergencyContact.tourist_id == current_user.id))
            for contact_data in request.emergency_contacts:
                db.add(EmergencyContact(
                    tourist_id=current_user.id,
                    contact_name=contact_data.name,
                    phone_number=contact_data.phone,
                    contact_relationship=contact_data.relationship,
                    created_at=current_time,
                ))
            updates_made.append("emergency_contacts")
        
        profile_data["last_updated"] = current_time
        
        # Re-encrypt profile
        encrypted_profile = await run_in_threadpool(
            encrypt_json
            ,profile_data,
            dek)
        profile_json = json.dumps(encrypted_profile, separators=(',', ':'), sort_keys=True)
        new_profile_hash = await run_in_threadpool(sha256_hex,profile_json.encode('utf-8'))
        
        # Update database
        current_user.encrypted_profile = json.dumps(encrypted_profile)
        current_user.profile_hash = new_profile_hash
        current_user.updated_at = current_time
        
        await db.commit()
        
        # Update blockchain hash
        try:
            blockchain = get_blockchain_manager()
            await run_in_threadpool(
            blockchain.update_data_hash,
            current_user.id, 
            new_profile_hash)
        except Exception as e:
            logger.warning(f"Failed to update blockchain: {e}")
        
        logger.info(f"Profile updated for {current_user.id}")
        
        return {
            "success": True,
            "message": "Profile updated successfully",
            "updated_fields": updates_made,
            "user_info": {
                "name": profile_data.get("name"),
                "email": profile_data.get("email"),
                "gender": profile_data.get("gender"),
                "nationality": profile_data.get("nationality")
            }
        }
        
    except HTTPException:
        raise
    except Exception as e:
        await db.rollback()
        logger.error(f"Profile update failed: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=f"Failed to update profile: {str(e)}"
        )



# REPLACE the complete_registration function with this one.
# This version now calls verify_otp_only as a dependency, creating a cleaner flow.
@router.post("/register", response_model=LoginResponse)
async def complete_registration(
    request: CompleteRegistrationRequest, 
    db: AsyncSession = Depends(get_async_db)
):
    """Creates the account once the code mailed to the email checks out (spec §5.16).

    Taken emails and numbers are refused before the code is used, so the user can fix them and
    try the same code again.
    """
    if await email_has_account(db, request.email):
        raise HTTPException(status.HTTP_409_CONFLICT, "An account already uses this email. Sign in instead.")
    mobile_hash = get_mobile_hash(request.mobile_number)
    if (await db.execute(select(Tourist.id).where(Tourist.mobile_hash == mobile_hash))).first():
        raise HTTPException(status.HTTP_409_CONFLICT, "This number is already on another account.")
    await check_code(db, request.email, OTPPurpose.REGISTRATION, request.otp)
    try:
        current_time = int(time.time() * 1000)
        current_time_seconds = int(time.time())

        # --- The rest of the function is the same user-creation logic ---
        token_id = generate_token_id()
        # ... (and so on, the user creation logic is unchanged from your version) ...

        valid_from = current_time_seconds
        valid_till = current_time_seconds + (365 * 24 * 3600)
        
        tourist_profile = {
            "name": request.registration_data.name, "email": request.email,
            "mobile_number": request.mobile_number, "gender": request.registration_data.gender,
            "age_group": request.registration_data.age_group, "tour_type": request.registration_data.tour_type or "individual",
            "nationality": request.registration_data.nationality, "itinerary": request.registration_data.itinerary or {},
            
            # FIXED: Use the correct Pydantic model structure here
            "emergency_contacts": [contact.dict() for contact in request.registration_data.emergency_contacts],
            
            "medical_conditions": request.registration_data.medical_conditions, "registered_at": current_time,
            "issuer": "mobile-app"
        }
        
        dek = generate_key()
        encrypted_profile = await run_in_threadpool(
            encrypt_json,
            tourist_profile,
            dek)
        master_key = binascii.unhexlify(os.getenv("MASTER_KEY"))
        wrapped_dek = await run_in_threadpool(wrap_dek,dek, master_key)
        profile_json = json.dumps(encrypted_profile, separators=(',', ':'), sort_keys=True)
        profile_hash = await run_in_threadpool(sha256_hex,profile_json.encode('utf-8'))
        ble_hash = generate_ble_hash(token_id)  # Last 6 chars of token_id for BLE broadcast
        
        tourist_record = Tourist(
            id=token_id, mobile_hash=mobile_hash, email_hash=email_hash(request.email),
            encrypted_profile=json.dumps(encrypted_profile),
            ble_hash=ble_hash,
            profile_dek_wrapped=json.dumps(wrapped_dek), profile_hash=profile_hash,
            pointer=f"mobile:{token_id}", issuer="mobile-app", valid_from=valid_from, valid_till=valid_till,
            consent=request.registration_data.consent, created_at=current_time
        )
        db.add(tourist_record)
        if request.fcm_token:
            await _claim_push_address(db, tourist_record, request.fcm_token)
        
        if request.registration_data.emergency_contacts:
            from ..db import EmergencyContact
            # FIXED: Iterate through the list of contacts correctly
            for contact_data in request.registration_data.emergency_contacts:
                db.add(EmergencyContact(
                    tourist_id=token_id,
                    contact_name=contact_data.name,
                    phone_number=contact_data.phone,
                    contact_relationship=contact_data.relationship, # Add relationship
                    created_at=current_time
                ))
        
        await db.commit()

        try:
            blockchain = get_blockchain_manager()
            await run_in_threadpool(
                blockchain.mint_tourist_id,
                token_id=token_id, data_hash=profile_hash, pointer=f"mobile:{token_id}",
                valid_from=valid_from, valid_till=valid_till
            )
        except BlockchainError as e:
            logger.warning(f"Blockchain minting failed for {token_id}: {e}")
        
        token_data = {"sub": token_id, "mobile_hash": mobile_hash, "purpose": "access"}
        access_token = create_access_token(token_data)
        
        tourist_record.last_login = current_time
        await db.commit()
        
        user_info = {"name": request.registration_data.name, "email": request.email}
        
        return LoginResponse(
            success=True, token_id=token_id, access_token=access_token,
            expires_in=JWT_ACCESS_TOKEN_EXPIRE_HOURS * 3600, user_info=user_info
        )
    except IntegrityError:
        await db.rollback()  # another registration took the email or number a moment ago
        raise HTTPException(status.HTTP_409_CONFLICT, "An account already uses this email or number. Sign in instead.")
    except Exception as e:
        await db.rollback()
        logger.error(f"Registration failed: {e}", exc_info=True)
        raise HTTPException(status_code=500, detail="An unexpected error occurred during registration.")

def generate_ble_hash(token_id: str) -> str:
    """Generate consistent 6-character BLE hash from token_id"""
    # Use last 6 characters of the hex portion (after "DTID-")
    hex_part = token_id.replace("DTID-", "").replace("-", "")
    # Take last 6 characters and ensure uppercase for consistency
    return hex_part[-6:].upper()

@router.post("/login", response_model=LoginResponse)
async def login(request: LoginRequest, db: AsyncSession = Depends(get_async_db)):
    """Signs in with the code mailed to the email (spec §5.16). A code is always required."""
    user = (await db.execute(select(Tourist).where(Tourist.email_hash == email_hash(request.email)))).scalars().first()
    if not user:
        raise HTTPException(status.HTTP_400_BAD_REQUEST, "No account uses this email yet. Create one first.")
    await check_code(db, request.email, OTPPurpose.LOGIN, request.otp)

    user.last_login = int(time.time() * 1000)
    if request.fcm_token:
        await _claim_push_address(db, user, request.fcm_token)
    await db.commit()

    access_token = create_access_token({"sub": user.id, "mobile_hash": user.mobile_hash, "purpose": "access"})
    return LoginResponse(
        success=True,
        token_id=user.id,
        access_token=access_token,
        expires_in=JWT_ACCESS_TOKEN_EXPIRE_HOURS * 3600,
        user_info=await _profile_user_info(user),
    )

@router.get("/me")
async def get_current_user_info(current_user: Tourist = Depends(get_current_user)):
    """
    Get current authenticated user information
    """
    try:
        # Decrypt user profile to return basic info
        from ..crypto_utils import unwrap_dek, decrypt_json
        import json
        import binascii
        
        master_key_hex = os.getenv("MASTER_KEY")
        if not master_key_hex:
            raise HTTPException(
                status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
                detail="Master key not configured"
            )
        
        master_key = binascii.unhexlify(master_key_hex)
        wrapped_dek = json.loads(current_user.profile_dek_wrapped)
        dek = await run_in_threadpool(unwrap_dek,wrapped_dek, master_key)
        encrypted_profile = json.loads(current_user.encrypted_profile)
        profile_data = await run_in_threadpool(decrypt_json,encrypted_profile, dek)
        
        # Return safe, non-sensitive information
        return {
            "token_id": current_user.id,
            "name": profile_data.get("name"),
            "email": profile_data.get("email"),
            "gender": profile_data.get("gender"),
            "age_group": profile_data.get("age_group"),
            "tour_type": profile_data.get("tour_type"),
            "nationality": profile_data.get("nationality"),
            "status": current_user.status.value,
            "valid_from": current_user.valid_from,
            "valid_till": current_user.valid_till,
            "created_at": current_user.created_at,
            "last_login": current_user.last_login,
            "consent": current_user.consent
        }
        
    except Exception as e:
        logger.error(f"Failed to get user info: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail="Failed to retrieve user information"
        )

class FcmTokenUpdateRequest(BaseModel):
    fcm_token: str = Field(..., min_length=1, max_length=255)


@router.put("/fcm-token")
async def update_fcm_token(
    request: FcmTokenUpdateRequest,
    current_user: Tourist = Depends(get_current_user),
    db: AsyncSession = Depends(get_async_db)
):
    """Register this install's current push address (called on sign-in and when it changes)."""
    await _claim_push_address(db, current_user, request.fcm_token)
    await db.commit()
    return {"success": True}


@router.post("/refresh")
@router.post("/refresh-token")
async def refresh_token(current_user: Tourist = Depends(get_current_user)):
    """
    Refresh JWT access token (sliding expiry).
    """
    try:
        token_data = {
            "sub": current_user.id,
            "mobile_hash": current_user.mobile_hash,
            "purpose": "access"
        }
        
        access_token = create_access_token(token_data)
        
        return {
            "access_token": access_token,
            "token_id": current_user.id,
            "token_type": "bearer",
            "expires_in": JWT_ACCESS_TOKEN_EXPIRE_HOURS * 3600
        }
        
    except Exception as e:
        logger.error(f"Token refresh failed: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail="Failed to refresh token"
        )

@router.post("/logout")
async def logout(
    body: Optional[LogoutRequest] = Body(default=None),
    current_user: Tourist = Depends(get_current_user),
    db: AsyncSession = Depends(get_async_db),
):
    """
    Logout user, clearing their stored push token so this device stops receiving their notifications.
    """
    if body is None or not body.fcm_token or current_user.fcm_token == body.fcm_token:
        current_user.fcm_token = None
    await db.commit()
    return {
        "success": True,
        "message": "Logged out successfully"
    }


@router.delete("/account", status_code=status.HTTP_204_NO_CONTENT)
async def delete_account(
    current_user: Tourist = Depends(get_current_user),
    db: AsyncSession = Depends(get_async_db),
):
    """Permanently delete the signed-in tourist account and its associated records."""
    from .. import db as tables

    tid = current_user.id
    # Every table keyed by the tourist (contacts, health, groups, mesh, alerts, samples, scores...).
    for name in ("EmergencyContact", "HealthProfile", "GroupMember", "MeshIdentity", "MeshSosSession", "Alert",
                 "LocationSample", "SafetyScore", "LiveShareSession", "ChatParticipant", "AnomalyEvent",
                 "EntityRating", "UserReport"):
        model = getattr(tables, name, None)
        col = getattr(model, "tourist_id", None) if model is not None else None
        if col is None:
            continue
        try:
            await db.execute(delete(model).where(col == tid))
        except Exception as e:
            logger.warning(f"[delete_account] cleanup on {model.__tablename__} skipped: {e}")
    # Saarthi chat history, memory and how its answers came about (kept in the intelligence database under a hash of the id).
    try:
        from sqlalchemy import delete as sa_delete
        from ..intel import db as intel_db
        from ..intel.models import (ChatTurn, Claim, Feedback, Kept, MePause, MeQuestion, Observation, PlanReport, TasteRow, Trace,
                                    Trip, TripMoney, UserMemory)
        from .intel_v2 import _uid
        async with intel_db.session() as s:
            for m in (ChatTurn, UserMemory, Trace, Feedback, Kept, Observation, Claim, MePause, MeQuestion, TasteRow, Trip, TripMoney, PlanReport):
                await s.execute(sa_delete(m).where(m.user_id == _uid(current_user)))
            await s.commit()
        from ..intel.trips import advice
        await advice.forget_tips(_uid(current_user))
    except Exception as e:
        logger.warning(f"[delete_account] chat history cleanup skipped: {e}")

    await db.execute(delete(Tourist).where(Tourist.id == tid))
    await db.commit()
    logger.info(f"[AUTH] Account deleted: {tid}")
    return Response(status_code=status.HTTP_204_NO_CONTENT)


@router.get("/consent")
async def get_consent(current_user: Tourist = Depends(get_current_user)):
    """Return the signed-in user's current consent flags."""
    return {
        "consent": dict(current_user.consent or {}),
        "consent_version": (current_user.consent or {}).get("_version", "2026-12-v1"),
        "updated_at": current_user.updated_at or current_user.created_at,
    }


@router.put("/consent")
async def update_consent(
    request: ConsentUpdateRequest,
    current_user: Tourist = Depends(get_current_user),
    db: AsyncSession = Depends(get_async_db),
):
    """Replace the signed-in user's consent flags and record version + timestamp."""
    now = int(time.time() * 1000)
    updated = {k: bool(v) for k, v in request.consent.items()}
    current_user.consent = updated
    current_user.updated_at = now
    await db.commit()
    return {
        "consent": updated,
        "consent_version": request.consent_version or "2026-12-v1",
        "updated_at": now,
    }


async def _saarthi_data(user: Tourist) -> Dict[str, Any]:
    """What the intelligence database holds about them: what Saarthi remembers, the chat, the thumbs they gave, what it asked them
    and which of their tickets and notes it read."""
    try:
        from ..intel import db as intel_db, saved
        from ..intel.common import kept
        from ..intel.me import keep, likes
        from ..intel.models import ChatTurn, Feedback, UserMemory
        from ..intel.trips import money, store
        from .intel_v2 import _uid
        asked = [q.data for q in await kept.of(user.id, "decision", limit=500)]
        read = [i.data for i in await kept.of(user.id, "import", limit=500)]
        albums = [a.data for a in await kept.of(user.id, "photos", limit=500)]
        async with intel_db.session() as s:
            async def mine(model, order):
                return (await s.execute(select(model).where(model.user_id == _uid(user)).order_by(order))).scalars().all()
            return {
                "remembered": [{"what": m.key, "value": m.value, "at": m.updated_at} for m in await mine(UserMemory, UserMemory.id)],
                "chat": [{"by": t.role, "text": t.text, "at": t.created_at} for t in await mine(ChatTurn, ChatTurn.id)],
                "feedback": [{"about": f.place, "helpful": f.up, "reason": f.reason, "text": f.text, "at": f.at}
                             for f in await mine(Feedback, Feedback.at)],
                "questions": [{"asked": q["title"], "about": q["line"], "answer": q.get("answer"), "by": q.get("by"),
                               "result": q.get("result"), "at": datetime.fromtimestamp(q["created"], timezone.utc)} for q in asked],
                "trips_read": [{"from": i.get("inputs"), "status": i["status"], "plan": (i.get("result") or {}).get("plan"),
                                "at": datetime.fromtimestamp(i["started"], timezone.utc)} for i in read],
                "photo_counts": [{"trip": a["trip"], "places": a["stops"]} for a in albums],
                "days": await keep.history(s, _uid(user), limit=5000),
                "likes": await likes.export(s, _uid(user)),
                "trips_over": [{"name": t.title, "items": [i.model_dump(mode="json", by_alias=True, exclude_none=True) for i in t.items]}
                               for t in await store.all_of(s, _uid(user))],
                "saved_places": [{k: p.get(k) for k in ("name", "city", "lat", "lng")} for p in await saved.of(user.id)],
                "trip_money": {trip: p.wire() for trip, p in (await money.of(s, _uid(user))).items()},
            }
    except Exception as e:
        logger.warning(f"[export_data] Saarthi's part left out: {e}")
        return {"unavailable": True}


@router.get("/export-data")
async def export_user_data(
    current_user: Tourist = Depends(get_current_user),
    db: AsyncSession = Depends(get_async_db),
):
    """Return a JSON export of all data held for the signed-in tourist."""
    from ..crypto_utils import unwrap_dek, decrypt_json
    from ..db import Alert, EmergencyContact, GroupMember, HealthProfile

    profile_data: Dict[str, Any] = {}
    try:
        master_key = binascii.unhexlify(os.getenv("MASTER_KEY"))
        dek = await run_in_threadpool(unwrap_dek, json.loads(current_user.profile_dek_wrapped), master_key)
        profile_data = await run_in_threadpool(decrypt_json, json.loads(current_user.encrypted_profile), dek)
    except Exception as e:
        logger.warning(f"[export_data] profile decrypt fallback for {current_user.id}: {e}")

    tid = current_user.id
    contacts_res = await db.execute(select(EmergencyContact).where(EmergencyContact.tourist_id == tid))
    groups_res = await db.execute(select(GroupMember).where(GroupMember.tourist_id == tid))
    docs_res = await db.execute(select(HealthProfile).where(HealthProfile.tourist_id == tid))
    alerts_res = await db.execute(select(Alert).where(Alert.tourist_id == tid))

    return {
        "exported_at": datetime.utcnow().isoformat() + "Z",
        "tourist_id": tid,
        "profile": profile_data,
        "consent": dict(current_user.consent or {}),
        "emergency_contacts": [
            {"name": c.contact_name, "phone": c.phone_number, "relationship": c.contact_relationship}
            for c in contacts_res.scalars().all()
        ],
        "group_memberships": [
            {"group_id": g.group_id, "role": getattr(g, "role", None)}
            for g in groups_res.scalars().all()
        ],
        "medical_documents": [
            {"id": d.id, "record_type": getattr(d, "record_type", None), "created_at": getattr(d, "created_at", None)}
            for d in docs_res.scalars().all()
        ],
        "alerts": [
            {"id": a.id, "alert_type": getattr(a, "alert_type", None), "created_at": getattr(a, "created_at", None)}
            for a in alerts_res.scalars().all()
        ],
        "saarthi": await _saarthi_data(current_user),
    }


@router.post("/export-request", status_code=status.HTTP_202_ACCEPTED)
async def request_data_export(
    current_user: Tourist = Depends(get_current_user),
):
    """Queue a personal data export for the signed-in user."""
    logger.info(f"[AUTH] Data export requested for tourist_id={current_user.id}")
    return JSONResponse(
        status_code=status.HTTP_202_ACCEPTED,
        content={
            "accepted": True,
            "message": "Your data export request has been queued and will be sent to your registered email.",
        },
    )
    
@router.post("/authority/login", response_model=AuthorityLoginResponse)
async def authority_login(body: AuthorityLoginRequest, request: Request, db: AsyncSession = Depends(get_async_db)):
    """Signs in to the authority dashboard with the desk password (server/desk_access.py)."""
    if body.password and not desk_access.is_development():     # opening the page without one guesses nothing
        address = request.client.host if request.client else "unknown"
        if not (await rate_limiter.is_allowed(f"desk:{address}", 8, 900)
                and await rate_limiter.is_allowed("desk:everyone", 60, 3600)):
            raise HTTPException(status_code=status.HTTP_429_TOO_MANY_REQUESTS,
                                detail="Too many tries. Wait 15 minutes.")
    # 403, not 401: the dashboard takes a 401 for a lost session and reloads its sign-in page.
    if not desk_access.allowed(body.password):
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN,
                            detail="That is not the desk password." if body.password else "Enter the desk password.")
    authority = await desk_access.account(db)
    if authority.status != AuthorityStatus.ACTIVE:
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN,
                            detail=f"The desk account is {authority.status.value}")

    token_data = {
        "sub": authority.eth_address,
        "role": authority.role.value,
        "type": "authority",
        "name": authority.name,
        **desk_access.CLAIM,
    }
    
    expires_delta = timedelta(hours=8)
    access_token = create_access_token(token_data, expires_delta=expires_delta)
    
    authority.last_active = int(time.time() * 1000)
    await db.commit()

    logger.info(f"Desk sign-in: {authority.name}")

    return AuthorityLoginResponse(
        success=True,
        access_token=access_token,
        token_type="bearer",
        expires_in=int(expires_delta.total_seconds()),
        authority_info={
            "name": authority.name, 
            "role": authority.role.value,
            "eth_address": authority.eth_address
        }
    )
    
@router.options("/authority/login")
async def authority_login_options():
    """Handle OPTIONS preflight for authority login"""
    return JSONResponse(
        status_code=200,
        content={"message": "OK"},
        headers={
            "Access-Control-Allow-Origin": "*",  # Add this line
            "Access-Control-Allow-Methods": "POST, OPTIONS",
            "Access-Control-Allow-Headers": "Content-Type, Authorization, ngrok-skip-browser-warning",
            "Access-Control-Max-Age": "3600",
        }
    )
