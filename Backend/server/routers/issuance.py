# server/routers/issuance.py
from fastapi import APIRouter, Depends, HTTPException, status
from fastapi.concurrency import run_in_threadpool
from pydantic import BaseModel, Field, validator
from typing import Dict, Any, List, Optional
import time
import json
import os
import logging
from sqlalchemy.orm import Session

from ..db import Authority, Tourist, EmergencyContact, TouristStatus
from ..crypto_utils import (
    generate_key, encrypt_json, wrap_dek, sha256_hex, 
    generate_token_id, CryptoError
)
from ..blockchain import get_blockchain_manager, BlockchainError
from .auth import get_current_admin, get_current_authority, get_current_user

logger = logging.getLogger(__name__)
router = APIRouter(prefix="/issuance", tags=["Issuance"])

from ..async_db import get_async_db
from sqlalchemy import delete, func, select, and_
from sqlalchemy.ext.asyncio import AsyncSession

# Pydantic models for request/response (kept for backward compatibility)

class DestinationModel(BaseModel):
    id: str
    name: str
    latitude: float
    longitude: float
    city: Optional[str] = None # Also good to make this optional
    place_id: Optional[str] = None # And this one
    
    date_range_start: Optional[str]
    date_range_end: Optional[str]
    # --- END OF FIX ---
    
    is_ai_suggestion: bool

class ItineraryResponse(BaseModel):
    success: bool
    destinations: List[DestinationModel]
    
    
class EmergencyContactModel(BaseModel):
    name: str = Field(..., min_length=1, max_length=255)
    contact_relationship: Optional[str] = Field(None, max_length=100)
    phone: str = Field(..., min_length=1, max_length=20)
    email: Optional[str] = Field(None, max_length=255)
    priority: int = Field(1, ge=1, le=10)

class TouristDataModel(BaseModel):
    name: str = Field(..., min_length=1, max_length=255)
    passport_number: Optional[str] = Field(None, max_length=50)
    nationality: Optional[str] = Field(None, max_length=100)
    date_of_birth: Optional[str] = Field(None)  # ISO date format
    emergency_contacts: List[EmergencyContactModel] = Field(default_factory=list)
    medical_info: Optional[Dict[str, Any]] = Field(default_factory=dict)
    special_needs: Optional[str] = Field(None, max_length=1000)
    planned_duration: Optional[int] = Field(None, description="Planned stay duration in days")
    entry_point: Optional[str] = Field(None, max_length=255)
    destinations: Optional[List[str]] = Field(default_factory=list)
    
    @validator('emergency_contacts')
    def validate_emergency_contacts(cls, v):
        if len(v) > 10:
            raise ValueError("Maximum 10 emergency contacts allowed")
        return v

class ConsentModel(BaseModel):
    share_with_police: bool = Field(True)
    share_with_medical: bool = Field(True)
    share_with_rescue: bool = Field(True)
    share_with_forest: bool = Field(False)
    location_tracking: bool = Field(True)
    emergency_override: bool = Field(True, description="Allow emergency access without explicit consent")
    data_retention_days: Optional[int] = Field(None, ge=1, le=3650)
    analytics_participation: bool = Field(False)

class IssueRequest(BaseModel):
    tourist_data: TouristDataModel
    issuer: str = Field("admin-issuer", max_length=128)
    valid_days: int = Field(30, ge=1, le=365, description="Validity period in days")
    consent: ConsentModel = Field(default_factory=ConsentModel)
    notes: Optional[str] = Field(None, max_length=1000)

class IssueResponse(BaseModel):
    success: bool
    token_id: str
    data_hash: str
    pointer: str
    valid_from: int
    valid_till: int
    blockchain_tx: str
    created_at: int
    message: str

class TokenStatusResponse(BaseModel):
    exists: bool
    token_id: Optional[str] = None
    valid: Optional[bool] = None
    revoked: Optional[bool] = None
    expired: Optional[bool] = None
    valid_from: Optional[int] = None
    valid_till: Optional[int] = None
    data_hash: Optional[str] = None
    pointer: Optional[str] = None
    created_at: Optional[int] = None
    issuer: Optional[str] = None

class RevokeRequest(BaseModel):
    token_id: str = Field(..., min_length=1)
    reason: str = Field(..., min_length=1, max_length=255)

class UpdateProfileRequest(BaseModel):
    name: Optional[str] = Field(None, min_length=1, max_length=255)
    email: Optional[str] = Field(None, max_length=255)
    emergency_contacts: Optional[List[EmergencyContactModel]] = Field(None)
    medical_conditions: Optional[str] = Field(None, max_length=1000)
    itinerary: Optional[Dict[str, Any]] = Field(None)
    consent: Optional[Dict[str, bool]] = Field(None)

@router.post("/issue", response_model=IssueResponse)
async def issue_dtid(request: IssueRequest, _: Authority = Depends(get_current_admin),
                     db: AsyncSession = Depends(get_async_db)):
    """
    Issue a new Digital Tourist ID (DTID) - Admin function for backward compatibility
    
    This endpoint is mainly for administrative issuance. 
    New users should register through /auth/register endpoint.
    """
    try:
        # Generate unique token ID
        token_id = generate_token_id()
        
        # Check if token ID already exists (very unlikely but worth checking)
        result = await db.execute(
                        select(Tourist).where(Tourist.id == token_id)

			)
        existing = result.scalars().first()
        if existing:
            # Generate a new one
            token_id = generate_token_id()
        
        current_time = int(time.time())
        current_time_ms = int(time.time() * 1000)
        
        # Calculate validity period
        valid_from = current_time
        valid_till = current_time + (request.valid_days * 24 * 3600)
        
        # Prepare tourist data for encryption
        tourist_profile = {
            "name": request.tourist_data.name,
            "passport_number": request.tourist_data.passport_number,
            "nationality": request.tourist_data.nationality,
            "date_of_birth": request.tourist_data.date_of_birth,
            "medical_info": request.tourist_data.medical_info,
            "special_needs": request.tourist_data.special_needs,
            "planned_duration": request.tourist_data.planned_duration,
            "entry_point": request.tourist_data.entry_point,
            "destinations": request.tourist_data.destinations,
            "emergency_contacts": [
                {
                    "name": contact.name,
                    "relationship": contact.contact_relationship,
                    "phone": contact.phone,
                    "email": contact.email,
                    "priority": contact.priority
                }
                for contact in request.tourist_data.emergency_contacts
            ],
            "issued_at": current_time,
            "issuer": request.issuer,
            "issue_method": "admin"
        }
        
        # Generate DEK (Data Encryption Key) and encrypt profile
        dek = generate_key()
        encrypted_profile = await run_in_threadpool(
            encrypt_json,
            tourist_profile,
            dek)
        
        # Get master key and wrap DEK
        master_key_hex = os.getenv("MASTER_KEY")
        if not master_key_hex:
            raise HTTPException(
                status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
                detail="Master key not configured"
            )
        
        import binascii
        master_key = binascii.unhexlify(master_key_hex)
        wrapped_dek = await run_in_threadpool(wrap_dek,dek, master_key)
        
        # Calculate profile hash
        profile_json = json.dumps(encrypted_profile, separators=(',', ':'), sort_keys=True)
        profile_hash = await run_in_threadpool(sha256_hex,profile_json.encode('utf-8'))
        
        # Create pointer
        pointer = f"admin:{token_id}"
        
        # Store in database (without mobile hash for admin-issued)
        tourist_record = Tourist(
            id=token_id,
            mobile_hash=f"admin-{token_id}",  # Placeholder for admin-issued
            encrypted_profile=json.dumps(encrypted_profile),
            profile_dek_wrapped=json.dumps(wrapped_dek),
            profile_hash=profile_hash,
            pointer=pointer,
            issuer=request.issuer,
            valid_from=valid_from,
            valid_till=valid_till,
            consent=request.consent.dict(),
            created_at=current_time_ms
        )
        
        db.add(tourist_record)
        
        # Add emergency contacts as separate records
        for i, contact in enumerate(request.tourist_data.emergency_contacts):
            emergency_contact = EmergencyContact(
                tourist_id=token_id,
                contact_name=contact.name,
                contact_relationship=contact.contact_relationship,
                phone_number=contact.phone,
                email=contact.email,
                priority_order=contact.priority,
                created_at=current_time_ms
            )
            db.add(emergency_contact)
        
        await db.commit()
        
        # Mint token on blockchain
        try:
            blockchain = get_blockchain_manager()
            tx_result = await run_in_threadpool(
                blockchain.mint_tourist_id,
                token_id=token_id,
                data_hash=profile_hash,
                pointer=pointer,
                valid_from=valid_from,
                valid_till=valid_till
            )
            
            blockchain_tx = tx_result['tx_hash']
            
        except BlockchainError as e:
            # Rollback database transaction
            await db.rollback()
            logger.error(f"Blockchain minting failed for {token_id}: {e}")
            raise HTTPException(
                status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
                detail=f"Failed to mint token on blockchain: {str(e)}"
            )
        
        logger.info(f"Successfully issued DTID {token_id} for {request.tourist_data.name}")
        
        return IssueResponse(
            success=True,
            token_id=token_id,
            data_hash=profile_hash,
            pointer=pointer,
            valid_from=valid_from,
            valid_till=valid_till,
            blockchain_tx=blockchain_tx,
            created_at=current_time_ms,
            message=f"DTID {token_id} issued successfully"
        )
        
    except CryptoError as e:
        logger.error(f"Encryption error during DTID issuance: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=f"Encryption failed: {str(e)}"
        )
    except Exception as e:
        await db.rollback()
        logger.error(f"Unexpected error during DTID issuance: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=f"Failed to issue DTID: {str(e)}"
        )

@router.get("/my-profile")
async def get_my_profile(current_user: Tourist = Depends(get_current_user)):
    """
    Get current user's complete profile (authenticated)
    """
    try:
        from ..crypto_utils import unwrap_dek, decrypt_json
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
        
        return {
            "success": True,
            "token_id": current_user.id,
            "profile": profile_data,
            "status": current_user.status.value,
            "valid_from": current_user.valid_from,
            "valid_till": current_user.valid_till,
            "consent": current_user.consent,
            "created_at": current_user.created_at,
            "last_updated": current_user.updated_at
        }
        
    except Exception as e:
        logger.error(f"Failed to decrypt profile for {current_user.id}: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail="Failed to retrieve profile"
        )



@router.get("/my-itinerary", response_model=ItineraryResponse)
async def get_my_itinerary(current_user: Tourist = Depends(get_current_user)):
    """
    Get the current user's travel itinerary (authenticated).
    """
    try:
        from ..crypto_utils import unwrap_dek, decrypt_json
        import binascii

        # --- 1. Decrypt the user's profile ---
        # This logic is the same as in get_my_profile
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
        
        # --- 2. Safely extract the itinerary data ---
        # Use .get() to avoid errors if the 'itinerary' or 'destinations' keys don't exist
        itinerary_data = profile_data.get("itinerary", {}) 
        destinations = itinerary_data.get("destinations", [])

        # --- 3. Return the formatted response ---
        return ItineraryResponse(success=True, destinations=destinations)
        
    except Exception as e:
        logger.error(f"Failed to get itinerary for {current_user.id}: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail="Failed to retrieve itinerary"
        )

class AddDestinationRequest(BaseModel):
    name: str = Field(..., min_length=1, max_length=200)
    latitude: float = Field(..., ge=-90, le=90)
    longitude: float = Field(..., ge=-180, le=180)
    city: Optional[str] = Field(None, max_length=120)
    place_id: Optional[str] = Field(None, max_length=120)
    date_range_start: Optional[str] = Field(None, max_length=40)
    date_range_end: Optional[str] = Field(None, max_length=40)
    is_ai_suggestion: bool = True


@router.post("/my-itinerary/destinations")
async def add_my_destination(
    request: AddDestinationRequest,
    current_user: Tourist = Depends(get_current_user),
    db: AsyncSession = Depends(get_async_db)
):
    """Add one stop to the traveller's itinerary (Saarthi's "Add to trip" button), keeping everything else in the
    encrypted profile as it is. A stop already there (same name, or within about 100 m) is not added twice."""
    from ..crypto_utils import unwrap_dek, decrypt_json
    import binascii
    import uuid

    master_key_hex = os.getenv("MASTER_KEY")
    if not master_key_hex:
        raise HTTPException(status_code=status.HTTP_500_INTERNAL_SERVER_ERROR, detail="Master key not configured")
    try:
        master_key = binascii.unhexlify(master_key_hex)
        dek = await run_in_threadpool(unwrap_dek, json.loads(current_user.profile_dek_wrapped), master_key)
        profile_data = await run_in_threadpool(decrypt_json, json.loads(current_user.encrypted_profile), dek)
        itinerary = profile_data.get("itinerary") or {}
        if not isinstance(itinerary, dict):
            itinerary = {"destinations": []}
        destinations = list(itinerary.get("destinations") or [])
        name = request.name.strip()
        for d in destinations:
            near = abs(float(d.get("latitude") or 0) - request.latitude) < 0.001 and \
                abs(float(d.get("longitude") or 0) - request.longitude) < 0.001
            if near or str(d.get("name") or "").strip().lower() == name.lower():
                return {"success": True, "added": False, "destination": d}
        dest = {
            "id": f"dest_{uuid.uuid4().hex[:12]}", "name": name,
            "latitude": request.latitude, "longitude": request.longitude,
            "city": request.city, "place_id": request.place_id,
            "date_range_start": request.date_range_start, "date_range_end": request.date_range_end,
            "is_ai_suggestion": request.is_ai_suggestion,
        }
        destinations.append(dest)
        itinerary["destinations"] = destinations
        profile_data["itinerary"] = itinerary
        now_ms = int(time.time() * 1000)
        profile_data["last_updated"] = now_ms
        encrypted_profile = await run_in_threadpool(encrypt_json, profile_data, dek)
        profile_json = json.dumps(encrypted_profile, separators=(',', ':'), sort_keys=True)
        new_hash = await run_in_threadpool(sha256_hex, profile_json.encode('utf-8'))
        current_user.encrypted_profile = json.dumps(encrypted_profile)
        current_user.profile_hash = new_hash
        current_user.updated_at = now_ms
        await db.commit()
    except HTTPException:
        raise
    except Exception as e:
        await db.rollback()
        logger.error(f"Adding a destination failed for {current_user.id}: {e}")
        raise HTTPException(status_code=status.HTTP_500_INTERNAL_SERVER_ERROR, detail="Could not add the stop")
    try:
        await run_in_threadpool(get_blockchain_manager().update_data_hash, current_user.id, new_hash)
    except Exception as e:  # noqa: BLE001 - the stop is saved; the chain hash catches up on the next update
        logger.warning(f"Failed to update blockchain hash: {e}")
    return {"success": True, "added": True, "destination": dest}


@router.put("/my-profile")
async def update_my_profile(
    request: UpdateProfileRequest,
    current_user: Tourist = Depends(get_current_user),
    db: AsyncSession = Depends(get_async_db)
):
    """
    Update current user's profile (authenticated)
    """
    try:
        from ..crypto_utils import unwrap_dek, decrypt_json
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
        
        # Update fields that were provided
        updates_made = []
        
        if request.name is not None:
            profile_data["name"] = request.name
            updates_made.append("name")
        
        if request.email is not None:
            profile_data["email"] = request.email
            updates_made.append("email")
        
        if request.medical_conditions is not None:
            profile_data["medical_conditions"] = request.medical_conditions
            updates_made.append("medical_conditions")
        
        if request.itinerary is not None:
            kept_plan = (profile_data.get("itinerary") or {}).get("plan") \
                if isinstance(profile_data.get("itinerary"), dict) else None
            profile_data["itinerary"] = request.itinerary
            if kept_plan and isinstance(request.itinerary, dict) and "plan" not in request.itinerary:
                profile_data["itinerary"] = {**request.itinerary, "plan": kept_plan}
            updates_made.append("itinerary")

        if request.consent is not None:
            merged_consent = dict(current_user.consent or {})
            merged_consent.update(request.consent)
            current_user.consent = merged_consent
            updates_made.append("consent")
        
        if request.emergency_contacts is not None:
            # Update emergency contacts in profile
            profile_data["emergency_contacts"] = [
                {
                    "name": contact.name,
                    "relationship": contact.contact_relationship,
                    "phone": contact.phone,
                    "email": contact.email,
                    "priority": contact.priority
                }
                for contact in request.emergency_contacts
            ]
            updates_made.append("emergency_contacts")
            
            # Update separate emergency contacts table
            # Remove existing contacts
            await db.execute(
                delete(EmergencyContact).where(
                    EmergencyContact.tourist_id == current_user.id
                )
            )
                        
            # Add new contacts
            for contact in request.emergency_contacts:
                emergency_contact = EmergencyContact(
                    tourist_id=current_user.id,
                    contact_name=contact.name,
                    contact_relationship=contact.contact_relationship,
                    phone_number=contact.phone,
                    email=contact.email,
                    priority_order=contact.priority,
                    created_at=current_time
                )
                db.add(emergency_contact)
        
        if not updates_made:
            
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="No updates provided"
            )
        
        # Mark profile as updated
        profile_data["last_updated"] = current_time
        
        # Re-encrypt the updated profile
        encrypted_profile = await run_in_threadpool(
            encrypt_json,
            profile_data,
            dek)
        
        # Calculate new profile hash
        profile_json = json.dumps(encrypted_profile, separators=(',', ':'), sort_keys=True)
        new_profile_hash = await run_in_threadpool(sha256_hex,profile_json.encode('utf-8'))
        
        # Update database
        current_user.encrypted_profile = json.dumps(encrypted_profile)
        current_user.profile_hash = new_profile_hash
        current_user.updated_at = current_time
        
        await db.commit()
        
        # Update blockchain hash for data integrity
        try:
            blockchain = get_blockchain_manager()
            await run_in_threadpool(
            blockchain.update_data_hash,
            current_user.id, 
            new_profile_hash)
            logger.info(f"Profile updated for {current_user.id}. New hash: {new_profile_hash}")
            
        except BlockchainError as e:
            logger.warning(f"Failed to update blockchain hash: {e}")
            # Continue - don't fail the update for blockchain issues
        
        logger.info(f"Profile updated for {current_user.id}. Fields: {', '.join(updates_made)}")
        
        return {
            "success": True,
            "message": f"Profile updated successfully. Updated fields: {', '.join(updates_made)}",
            "updated_at": current_time,
            "new_data_hash": new_profile_hash
        }
        
    except HTTPException:
        raise
    except Exception as e:
        await db.rollback()
        logger.error(f"Profile update failed for {current_user.id}: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=f"Failed to update profile: {str(e)}"
        )

@router.get("/status/{token_id}", response_model=TokenStatusResponse)
async def get_token_status(token_id: str, _: Authority = Depends(get_current_authority),
                           db: AsyncSession = Depends(get_async_db)):
    """
    Get the current status of a DTID token
    
    Checks both database and blockchain for token information
    """
    try:
        # Normalize token ID
        token_id = token_id.strip().upper()
        logger.info(f"[TOKEN_STATUS] Checking token: {token_id}")
        
        # Check database
        result = await db.execute(
                        select(Tourist).where(Tourist.id == token_id)

			)
        tourist = result.scalars().first()
        
        if not tourist:
            logger.warning(f"[TOKEN_STATUS] Token not found in database: {token_id}")
            return TokenStatusResponse(exists=False)
        
        logger.info(f"[TOKEN_STATUS] Token found in database")
        
        # Check blockchain
        try:
            blockchain = get_blockchain_manager()
            validation_result = await run_in_threadpool(blockchain.verify_token_validity,
                                                        token_id)
            
            logger.info(f"[TOKEN_STATUS] Blockchain validation: {validation_result}")
            
            return TokenStatusResponse(
                exists=True,
                token_id=token_id,
                valid=validation_result.get('valid', False),
                revoked=validation_result.get('revoked', False),
                expired=validation_result.get('expired', False),
                valid_from=tourist.valid_from,
                valid_till=tourist.valid_till,
                data_hash=validation_result.get('data_hash'),
                pointer=tourist.pointer,
                created_at=tourist.created_at,
                issuer=tourist.issuer
            )
            
        except BlockchainError as e:
            logger.error(f"[TOKEN_STATUS] Blockchain query failed: {e}")
            # Return database info only
            current_time = int(time.time())
            return TokenStatusResponse(
                exists=True,
                token_id=token_id,
                valid=current_time >= tourist.valid_from and current_time <= tourist.valid_till,
                revoked=tourist.status.value == 'REVOKED',
                expired=current_time > tourist.valid_till,
                valid_from=tourist.valid_from,
                valid_till=tourist.valid_till,
                data_hash=tourist.profile_hash,
                pointer=tourist.pointer,
                created_at=tourist.created_at,
                issuer=tourist.issuer
            )
            
    except Exception as e:
        logger.error(f"[TOKEN_STATUS] Error checking token status: {e}", exc_info=True)
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=f"Failed to check token status: {str(e)}"
        )
        
@router.get("/my-status")
async def get_my_status(
    current_user: Tourist = Depends(get_current_user),
    db: AsyncSession = Depends(get_async_db)
):
    return await get_token_status(current_user.id, db)


@router.post("/revoke")
async def revoke_dtid(request: RevokeRequest, _: Authority = Depends(get_current_admin),
                      db: AsyncSession = Depends(get_async_db)):
    """
    Revoke a DTID token - Admin function
    
    This will mark the token as revoked both in database and blockchain
    """
    try:
        # Check if token exists
        result = await db.execute(
                        select(Tourist).where(Tourist.id == request.token_id)

			)
        tourist = result.scalars().first()
        if not tourist:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail=f"Token {request.token_id} not found"
            )
        
        # Check if already revoked
        if tourist.status.value == 'REVOKED':
            return {
                "success": False,
                "message": f"Token {request.token_id} is already revoked"
            }
        
        # Revoke on blockchain first
        try:
            blockchain = get_blockchain_manager()
            tx_result = await run_in_threadpool(
                blockchain.revoke_tourist_id,
                request.token_id, 
                request.reason)
            blockchain_tx = tx_result['tx_hash']
            
        except BlockchainError as e:
            logger.error(f"Blockchain revocation failed for {request.token_id}: {e}")
            raise HTTPException(
                status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
                detail=f"Failed to revoke token on blockchain: {str(e)}"
            )
        
        # Update database
        tourist.status = TouristStatus.REVOKED
        tourist.updated_at = int(time.time() * 1000)
        
        await db.commit()
        
        logger.info(f"Successfully revoked DTID {request.token_id}. Reason: {request.reason}")
        
        return {
            "success": True,
            "token_id": request.token_id,
            "blockchain_tx": blockchain_tx,
            "message": f"Token {request.token_id} revoked successfully",
            "reason": request.reason,
            "revoked_at": tourist.updated_at
        }
        
    except HTTPException:
        raise
    except Exception as e:
        await db.rollback()
        logger.error(f"Unexpected error during token revocation: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=f"Failed to revoke token: {str(e)}"
        )

@router.get("/list")
async def list_tokens(
    limit: int = 50,
    offset: int = 0,
    status_filter: Optional[str] = None,
    _: Authority = Depends(get_current_authority),
    db: AsyncSession = Depends(get_async_db)
):
    """
    List DTID tokens with pagination and filtering - Admin function
    """
    try:
        stmt = select(Tourist)
        
        # Apply status filter if provided
        if status_filter:
            try:
                # Ensure consistent case handling
                status_value = status_filter.upper()
                if status_value == 'EXPIRED':
                    # Handle the case where status_filter is 'EXPIRED' but we need 'SUSPENDED' 
                    # or implement proper expiry logic
                    current_time = int(time.time())
                    stmt = stmt.where(Tourist.valid_till < current_time)
                else:
                    status_enum = TouristStatus(status_value)
                    stmt = stmt.where(Tourist.status == status_enum)
            except ValueError:
                raise HTTPException(
                    status_code=status.HTTP_400_BAD_REQUEST,
                    detail=f"Invalid status filter. Valid options: {[s.value for s in TouristStatus]}"
                )
        
        # Get total count
        count_stmt = select(func.count(Tourist.id))

        if status_filter:
            if status_value == "EXPIRED":
                count_stmt = count_stmt.where(Tourist.valid_till < current_time)
            else:
                count_stmt = count_stmt.where(Tourist.status == status_enum)

        total_count = (await db.execute(count_stmt)).scalar_one()


        stmt = stmt.offset(offset).limit(limit)
        result = await db.execute(stmt)
        tourists = result.scalars().all()

        
        # Format response
        tokens = []
        for tourist in tourists:
            tokens.append({
                "token_id": tourist.id,
                "issuer": tourist.issuer,
                "status": tourist.status.value,
                "valid_from": tourist.valid_from,
                "valid_till": tourist.valid_till,
                "created_at": tourist.created_at,
                "last_login": tourist.last_login,
                "pointer": tourist.pointer,
                "data_hash": tourist.profile_hash
            })
        
        return {
            "success": True,
            "total_count": total_count,
            "returned_count": len(tokens),
            "offset": offset,
            "limit": limit,
            "tokens": tokens
        }
        
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Error listing tokens: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=f"Failed to list tokens: {str(e)}"
        )

@router.get("/stats")
async def get_issuance_stats(_: Authority = Depends(get_current_authority), db: AsyncSession = Depends(get_async_db)):
    """
    Get statistics about issued tokens
    """
    try:
        from sqlalchemy import func
        
        # Get counts by status
        result = await db.execute(
                        select(
            Tourist.status, func.count(Tourist.id)
        ).group_by(Tourist.status)

			)
        status_counts = result.all()
        
        # Get recent issuance counts (last 7 days)
        seven_days_ago = int((time.time() - 7*24*3600) * 1000)
        recent_count = (
            await db.execute(
                select(func.count(Tourist.id))
                .where(Tourist.created_at >= seven_days_ago)
            )
        ).scalar_one()

        
        # Get expiring soon count (next 7 days)
        seven_days_future = int(time.time() + 7*24*3600)
        expiring_soon = (await db.execute(
                       select(func.count(Tourist.id)).where(
            Tourist.valid_till <= seven_days_future,
            Tourist.valid_till >= int(time.time()),
            Tourist.status == TouristStatus.ACTIVE
        )

			)).scalar_one()
        
        # Get mobile registered vs admin issued counts
        mobile_registered = (await db.execute(
                        select(func.count(Tourist.id)).where(
            ~Tourist.mobile_hash.like('admin-%')
        )

			)).scalar_one()
        admin_issued = (await db.execute(
                        select(func.count(Tourist.id)).where(
            Tourist.mobile_hash.like('admin-%')
        )

			)).scalar_one()
        
        
        # Format status counts
        status_breakdown = {}
        total_tokens = 0
        for tourist_status, count in status_counts:
            status_breakdown[tourist_status.value] = count
            total_tokens += count
        
        return {
            "success": True,
            "total_tokens": total_tokens,
            "mobile_registered": mobile_registered,
            "admin_issued": admin_issued,
            "status_breakdown": status_breakdown,
            "recent_issuances_7d": recent_count,
            "expiring_soon_7d": expiring_soon,
            "generated_at": int(time.time() * 1000)
        }
        
    except Exception as e:
        logger.error(f"Error getting issuance stats: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=f"Failed to get statistics: {str(e)}"
        )