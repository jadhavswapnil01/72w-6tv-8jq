# Backend/server/medical/database.py
import json
import logging
from typing import Dict, Any, List, Optional
from datetime import datetime
from sqlalchemy.orm import Session
from sqlalchemy import text
from sqlalchemy.ext.asyncio import AsyncSession
logger = logging.getLogger(__name__)
import os

class MedicalDatabaseManager:
    """Database operations for medical records"""
    
    async def add_medical_record(self, file_hash: str, filename: str, tourist_id: str,
                          ipfs_cid: str, encrypted_dek: str, file_size: int,
                          record_type: str, detected_type: str, confidence_score: float,
                          anomalies: list, blockchain_tx: str, created_at: int,
                          db: AsyncSession) -> bool:
        """Add medical record to database"""
        try:
            query = text("""
                INSERT INTO medical_records 
                (file_hash, filename, tourist_id, ipfs_cid, encrypted_dek, file_size,
                 record_type, detected_type, confidence_score, anomalies, blockchain_tx,
                 upload_date, created_at)
                VALUES (:file_hash, :filename, :tourist_id, :ipfs_cid, :encrypted_dek,
                        :file_size, :record_type, :detected_type, :confidence_score,
                        :anomalies, :blockchain_tx, :upload_date, :created_at)
            """)
            
            await db.execute(query, {
                'file_hash': file_hash,
                'filename': filename,
                'tourist_id': tourist_id,
                'ipfs_cid': ipfs_cid,
                'encrypted_dek': encrypted_dek,
                'file_size': file_size,
                'record_type': record_type,
                'detected_type': detected_type,
                'confidence_score': confidence_score,
                'anomalies': json.dumps(anomalies) if anomalies else None,
                'blockchain_tx': blockchain_tx,
                'upload_date': datetime.fromtimestamp(created_at / 1000),
                'created_at': created_at
            })
            await db.commit()
            return True
        except Exception as e:
            await db.rollback()
            logger.error(f"Add record failed: {e}")
            return False
    
    # async def get_record_by_hash(self, file_hash: str, db: AsyncSession) -> Optional[Dict]:
    #     """Get medical record by hash"""
    #     try:
    #         query = text("""
    #             SELECT file_hash, filename, tourist_id, ipfs_cid, encrypted_dek,
    #                    file_size, record_type, detected_type, confidence_score,
    #                    upload_date, created_at
    #             FROM medical_records
    #             WHERE file_hash = :file_hash
    #         """)
            
    #         result = await db.execute(query, {'file_hash': file_hash}).fetchone()
            
    #         if result:
    #             return {
    #                 'file_hash': result[0],
    #                 'filename': result[1],
    #                 'tourist_id': result[2],
    #                 'ipfs_cid': result[3],
    #                 'encrypted_dek': result[4],
    #                 'file_size': result[5],
    #                 'record_type': result[6],
    #                 'detected_type': result[7],
    #                 'confidence_score': result[8],
    #                 'upload_date': result[9].isoformat() if result[9] else None,
    #                 'created_at': result[10]
    #             }
    #         return None
    #     except Exception as e:
    #         logger.error(f"Get record failed: {e}")
    #         return None
    
    async def get_tourist_records(self, tourist_id: str, db: AsyncSession) -> List[Dict]:
        """Get all records for a tourist"""
        try:
            query = text("""
                SELECT file_hash, filename, upload_date, file_size,
                       record_type, detected_type, confidence_score
                FROM medical_records
                WHERE tourist_id = :tourist_id
                ORDER BY upload_date DESC
            """)
            
            results1 = await db.execute(query, {'tourist_id': tourist_id})
            results= results1.fetchall()
            records = []
            for row in results:
                records.append({
                    'file_hash': row[0],
                    'filename': row[1],
                    'upload_date': row[2].isoformat() if row[2] else None,
                    'file_size': row[3],
                    'record_type': row[4],
                    'detected_type': row[5],
                    'confidence_score': row[6]
                })
            
            return records
        except Exception as e:
            logger.error(f"Get tourist records failed: {e}")
            return []
    
    async def create_sharing_bundle(self, bundle_id: str, tourist_id: str, bundle_name: str,
                             record_hashes: list, temp_public_key: str, expires_at: int,
                             created_at: int, db: Session) -> bool:
        """Create sharing bundle"""
        try:
            query = text("""
                INSERT INTO medical_sharing_bundles
                (bundle_id, tourist_id, bundle_name, record_hashes, temp_public_key,
                 expires_at, is_active, created_at)
                VALUES (:bundle_id, :tourist_id, :bundle_name, :record_hashes,
                        :temp_public_key, :expires_at, 1, :created_at)
            """)
            
            await db.execute(query, {
                'bundle_id': bundle_id,
                'tourist_id': tourist_id,
                'bundle_name': bundle_name,
                'record_hashes': json.dumps(record_hashes),
                'temp_public_key': temp_public_key,
                'expires_at': expires_at,
                'created_at': created_at
            })
            await db.commit()
            return True
        except Exception as e:
            await db.rollback()
            logger.error(f"Create bundle failed: {e}")
            return False
        
        
    # async def add_medical_record_with_analysis(
    #     self, file_hash: str, filename: str, tourist_id: str,
    #     ipfs_cid: str, encrypted_dek: str, file_size: int,
    #     record_type: str, detected_type: str, confidence_score: float,
    #     analysis_for_patient: str, analysis_for_doctor: str, 
    #     medication_history: str, analysis_status: str, analyzed_at: int,
    #     blockchain_tx: str, created_at: int, db: AsyncSession
    # ) -> bool:
    #     """Add medical record with ML analysis to database"""
    #     try:
    #         query = text("""
    #             INSERT INTO medical_records 
    #             (file_hash, filename, tourist_id, ipfs_cid, encrypted_dek, file_size,
    #             record_type, detected_type, confidence_score,
    #             analysis_for_patient, analysis_for_doctor, medication_history,
    #             analysis_status, analyzed_at, blockchain_tx,
    #             upload_date, created_at)
    #             VALUES (:file_hash, :filename, :tourist_id, :ipfs_cid, :encrypted_dek,
    #                     :file_size, :record_type, :detected_type, :confidence_score,
    #                     :analysis_for_patient, :analysis_for_doctor, :medication_history,
    #                     :analysis_status, :analyzed_at, :blockchain_tx,
    #                     :upload_date, :created_at)
    #         """)
            
    #         await db.execute(query, {
    #             'file_hash': file_hash,
    #             'filename': filename,
    #             'tourist_id': tourist_id,
    #             'ipfs_cid': ipfs_cid,
    #             'encrypted_dek': encrypted_dek,
    #             'file_size': file_size,
    #             'record_type': record_type,
    #             'detected_type': detected_type,
    #             'confidence_score': confidence_score,
    #             'analysis_for_patient': analysis_for_patient,
    #             'analysis_for_doctor': analysis_for_doctor,
    #             'medication_history': medication_history,
    #             'analysis_status': analysis_status,
    #             'analyzed_at': analyzed_at,
    #             'blockchain_tx': blockchain_tx,
    #             'upload_date': datetime.fromtimestamp(created_at / 1000),
    #             'created_at': created_at
    #         })
    #         await db.commit()
    #         return True
    #     except Exception as e:
    #         await db.rollback()
    #         logger.error(f"Add record with analysis failed: {e}")
    #         return False

    async def get_tourist_records_with_analysis(self, tourist_id: str, db: AsyncSession) -> List[Dict]:
        """Get all records for a tourist with analysis status"""
        try:
            query = text("""
                SELECT file_hash, filename, upload_date, file_size,
                    record_type, detected_type, confidence_score,
                    analysis_status, analyzed_at,
                    CASE 
                        WHEN analysis_for_patient IS NOT NULL 
                        THEN JSON_LENGTH(analysis_for_patient) > 2
                        ELSE FALSE 
                    END as has_analysis
                FROM medical_records
                WHERE tourist_id = :tourist_id
                ORDER BY upload_date DESC
            """)
            
            results1 = await db.execute(query, {'tourist_id': tourist_id})
            results= results1.fetchall()
            records = []
            for row in results:
                records.append({
                    'file_hash': row[0],
                    'filename': row[1],
                    'upload_date': row[2].isoformat() if row[2] else None,
                    'file_size': row[3],
                    'record_type': row[4],
                    'detected_type': row[5],
                    'confidence_score': row[6],
                    'analysis_status': row[7],
                    'analyzed_at': row[8],
                    'has_analysis': bool(row[9])
                })
            
            return records
        except Exception as e:
            logger.error(f"Get tourist records with analysis failed: {e}")
            return []

    async def get_record_by_hash(self, file_hash: str, db: AsyncSession):
        """Get medical record by hash (UPDATED with analysis fields)"""
        try:
            query = text("""
                SELECT file_hash, filename, tourist_id, ipfs_cid, encrypted_dek,
                    file_size, record_type, detected_type, confidence_score,
                    upload_date, created_at, analysis_status, analyzed_at,
                    analysis_for_patient, analysis_for_doctor, medication_history
                FROM medical_records
                WHERE file_hash = :file_hash
            """)
            
            result1 = await db.execute(query, {'file_hash': file_hash})
            result= result1.fetchone()
            
            if result:
                return {
                    'file_hash': result[0],
                    'filename': result[1],
                    'tourist_id': result[2],
                    'ipfs_cid': result[3],
                    'encrypted_dek': result[4],
                    'file_size': result[5],
                    'record_type': result[6],
                    'detected_type': result[7],
                    'confidence_score': result[8],
                    'upload_date': result[9].isoformat() if result[9] else None,
                    'created_at': result[10],
                    'analysis_status': result[11],
                    'analyzed_at': result[12],
                    'analysis_for_patient': result[13],
                    'analysis_for_doctor': result[14],
                    'medication_history': result[15]
                }
            return None
        except Exception as e:
            logger.error(f"Get record failed: {e}")
            return None
    
    async def get_bundle_by_id(self, bundle_id: str, db: AsyncSession) -> Optional[Dict]:
        """Get bundle by ID"""
        try:
            query = text("""
                SELECT bundle_id, tourist_id, bundle_name, record_hashes,
                       temp_public_key, expires_at, is_active, created_at
                FROM medical_sharing_bundles
                WHERE bundle_id = :bundle_id AND is_active = 1
            """)
            
            result1 = await db.execute(query, {'bundle_id': bundle_id})
            result= result1.fetchone()
            if result:
                return {
                    'bundle_id': result[0],
                    'tourist_id': result[1],
                    'bundle_name': result[2],
                    'record_hashes': json.loads(result[3]),
                    'temp_public_key': result[4],
                    'expires_at': result[5],
                    'is_active': result[6],
                    'created_at': result[7]
                }
            return None
        except Exception as e:
            logger.error(f"Get bundle failed: {e}")
            return None
    
    async def create_access_token(self, token: str, tourist_id: str, expires_at: int,
                           bundle_id: str = None, file_hash: str = None,
                           temp_private_key: str = None, created_at: int = None,
                           db: AsyncSession = None) -> bool:
        """Create access token"""
        try:
            token_type = 'bundle' if bundle_id else 'single'
            
            query = text("""
                INSERT INTO medical_access_tokens
                (token, bundle_id, file_hash, tourist_id, token_type,
                 temp_private_key, expires_at, is_used, created_at)
                VALUES (:token, :bundle_id, :file_hash, :tourist_id, :token_type,
                        :temp_private_key, :expires_at, 0, :created_at)
            """)
            
            await db.execute(query, {
                'token': token,
                'bundle_id': bundle_id,
                'file_hash': file_hash,
                'tourist_id': tourist_id,
                'token_type': token_type,
                'temp_private_key': temp_private_key,
                'expires_at': expires_at,
                'created_at': created_at or int(datetime.now().timestamp() * 1000)
            })
            await db.commit()
            return True
        except Exception as e:
            await db.rollback()
            logger.error(f"Create token failed: {e}")
            return False
    
    async def validate_and_use_token(self, token: str, accessed_by: str, access_ip: str,
                               user_agent: str, used_at: int, db: AsyncSession) -> Optional[Dict]:
        """Validate and mark token as used"""
        try:
            # Get token with lock
            query = text("""
                SELECT token, bundle_id, file_hash, tourist_id, token_type,
                       temp_private_key, expires_at, is_used
                FROM medical_access_tokens
                WHERE token = :token
                FOR UPDATE
            """)
            
            result1 = await db.execute(query, {'token': token})
            result= result1.fetchone()
            if not result:
                return None
            
            # Check expiry and usage
            if result[6] < int(datetime.now().timestamp() * 1000):
                return None
            
            if result[7]:  # is_used
                return None
            
            # Mark as used
            update_query = text("""
                UPDATE medical_access_tokens
                SET is_used = 1, used_at = :used_at, accessed_by = :accessed_by,
                    access_ip = :access_ip, user_agent = :user_agent
                WHERE token = :token
            """)
            
            await db.execute(update_query, {
                'token': token,
                'used_at': used_at,
                'accessed_by': accessed_by,
                'access_ip': access_ip,
                'user_agent': user_agent
            })
            
            # Get bundle info if exists
            bundle_name = None
            if result[1]:  # bundle_id
                bundle = self.get_bundle_by_id(result[1], db)
                if bundle:
                    bundle_name = bundle['bundle_name']
            
            await db.commit()
            
            return {
                'token': result[0],
                'bundle_id': result[1],
                'file_hash': result[2],
                'tourist_id': result[3],
                'token_type': result[4],
                'temp_private_key': result[5],
                'expires_at': result[6],
                'bundle_name': bundle_name
            }
            
        except Exception as e:
            await db.rollback()
            logger.error(f"Validate token failed: {e}")
            return None
    
    async def get_token_data(self, token: str, db: AsyncSession) -> Optional[Dict]:
        """Get token data without marking as used"""
        try:
            query = text("""
                SELECT token, bundle_id, file_hash, tourist_id, token_type,
                       temp_private_key, expires_at, is_used
                FROM medical_access_tokens
                WHERE token = :token AND is_used = 1
            """)
            
            result1 = await db.execute(query, {'token': token})
            result=result1.fetchone()
            
            if result:
                return {
                    'token': result[0],
                    'bundle_id': result[1],
                    'file_hash': result[2],
                    'tourist_id': result[3],
                    'token_type': result[4],
                    'temp_private_key': result[5],
                    'expires_at': result[6]
                }
            return None
        except Exception as e:
            logger.error(f"Get token data failed: {e}")
            return None
    
    async def store_shared_dek(self, file_hash: str, encrypted_dek: str, tourist_id: str,
                        created_at: int, db: AsyncSession) -> bool:
        """Store shared DEK"""
        try:
            query = text("""
                INSERT INTO medical_shared_deks
                (file_hash, tourist_id, encrypted_dek, created_at)
                VALUES (:file_hash, :tourist_id, :encrypted_dek, :created_at)
            """)
            
            await db.execute(query, {
                'file_hash': file_hash,
                'tourist_id': tourist_id,
                'encrypted_dek': encrypted_dek,
                'created_at': created_at
            })
            await db.commit()
            return True
        except Exception as e:
            await db.rollback()
            logger.error(f"Store shared DEK failed: {e}")
            return False
    
    async def get_shared_dek(self, file_hash: str, tourist_id: str, db: AsyncSession) -> Optional[Dict]:
        """Get shared DEK"""
        try:
            query = text("""
                SELECT file_hash, encrypted_dek, created_at
                FROM medical_shared_deks
                WHERE file_hash = :file_hash AND tourist_id = :tourist_id
                ORDER BY created_at DESC
                LIMIT 1
            """)
            
            result1 = await db.execute(query, {
                'file_hash': file_hash,
                'tourist_id': tourist_id
            })
            result = result1.fetchone()
            
            if result:
                return {
                    'file_hash': result[0],
                    'encrypted_dek': result[1],
                    'created_at': result[2]
                }
            return None
        except Exception as e:
            logger.error(f"Get shared DEK failed: {e}")
            return None
        
    async def add_medical_record_with_analysis(
        self, file_hash: str, filename: str, tourist_id: str,
        ipfs_cid: str, encrypted_dek: str, file_size: int,
        file_type: str = None,  # NEW parameter
        record_type: str = None, detected_type: str = None, confidence_score: float = 0.0,
        analysis_for_patient: str = None, analysis_for_doctor: str = None, 
        medication_history: str = None, analysis_status: str = None, analyzed_at: int = None,
        blockchain_tx: str = None, created_at: int = None, db: AsyncSession = None
    ) -> bool:
        """Add medical record with ML analysis to database"""
        try:
            query = text("""
                INSERT INTO medical_records 
                (file_hash, filename, tourist_id, ipfs_cid, encrypted_dek, file_size,
                file_type, record_type, detected_type, confidence_score,
                analysis_for_patient, analysis_for_doctor, medication_history,
                analysis_status, analyzed_at, blockchain_tx,
                upload_date, created_at)
                VALUES (:file_hash, :filename, :tourist_id, :ipfs_cid, :encrypted_dek,
                        :file_size, :file_type, :record_type, :detected_type, :confidence_score,
                        :analysis_for_patient, :analysis_for_doctor, :medication_history,
                        :analysis_status, :analyzed_at, :blockchain_tx,
                        :upload_date, :created_at)
            """)
            
            await db.execute(query, {
                'file_hash': file_hash,
                'filename': filename,
                'tourist_id': tourist_id,
                'ipfs_cid': ipfs_cid,
                'encrypted_dek': encrypted_dek,
                'file_size': file_size,
                'file_type': file_type,  # NEW
                'record_type': record_type,
                'detected_type': detected_type,
                'confidence_score': confidence_score,
                'analysis_for_patient': analysis_for_patient,
                'analysis_for_doctor': analysis_for_doctor,
                'medication_history': medication_history,
                'analysis_status': analysis_status,
                'analyzed_at': analyzed_at,
                'blockchain_tx': blockchain_tx,
                'upload_date': datetime.fromtimestamp(created_at / 1000),
                'created_at': created_at
            })
            await db.commit()
            return True
        except Exception as e:
            await db.rollback()
            logger.error(f"Add record with analysis failed: {e}")
            return False
    
    async def add_audit_log(self, action: str, tourist_id: str = None, file_hash: str = None,
                     bundle_id: str = None, authority_address: str = None,
                     ip_address: str = None, user_agent: str = None,
                     details: dict = None, success: bool = True, db: AsyncSession = None):
        """Add audit log entry"""
        try:
            current_time = int(datetime.now().timestamp() * 1000)
            
            query = text("""
                INSERT INTO medical_audit_log
                (action, tourist_id, file_hash, bundle_id, authority_address,
                 ip_address, user_agent, details, success, timestamp)
                VALUES (:action, :tourist_id, :file_hash, :bundle_id, :authority_address,
                        :ip_address, :user_agent, :details, :success, :timestamp)
            """)
            
            await db.execute(query, {
                'action': action,
                'tourist_id': tourist_id,
                'file_hash': file_hash,
                'bundle_id': bundle_id,
                'authority_address': authority_address,
                'ip_address': ip_address,
                'user_agent': user_agent,
                'details': json.dumps(details) if details else None,
                'success': success,
                'timestamp': current_time
            })
            await db.commit()
        except Exception as e:
            await db.rollback()
            logger.error(f"Add audit log failed: {e}")

# Global instance
medical_db_manager = MedicalDatabaseManager()