import os
import base64
import binascii
import json
import logging
from typing import Tuple
from cryptography.hazmat.primitives import hashes, serialization, padding as crypto_padding
from cryptography.hazmat.primitives.asymmetric import rsa, padding
from cryptography.hazmat.primitives.ciphers import Cipher, algorithms, modes
from cryptography.hazmat.backends import default_backend

logger = logging.getLogger(__name__)

class MedicalEncryptionManager:
    def __init__(self):
        self.backend = default_backend()
    
    def generate_symmetric_key(self) -> bytes:
        """Generate DEK"""
        return os.urandom(32)
    
    def encrypt_file_with_dek(self, content: bytes, dek: bytes) -> bytes:
        """Encrypt file with DEK"""
        iv = os.urandom(16)
        cipher = Cipher(algorithms.AES(dek), modes.CBC(iv), backend=self.backend)
        encryptor = cipher.encryptor()
        
        padder = crypto_padding.PKCS7(128).padder()
        padded = padder.update(content) + padder.finalize()
        encrypted = encryptor.update(padded) + encryptor.finalize()
        
        return iv + encrypted
    
    def decrypt_file_with_dek(self, encrypted: bytes, dek: bytes) -> bytes:
        """Decrypt file with DEK"""
        iv = encrypted[:16]
        data = encrypted[16:]
        
        cipher = Cipher(algorithms.AES(dek), modes.CBC(iv), backend=self.backend)
        decryptor = cipher.decryptor()
        padded = decryptor.update(data) + decryptor.finalize()
        
        unpadder = crypto_padding.PKCS7(128).unpadder()
        return unpadder.update(padded) + unpadder.finalize()
    
    def generate_patient_keypair(self) -> Tuple[str, str]:
        """Generate RSA keypair"""
        private_key = rsa.generate_private_key(
            public_exponent=65537,
            key_size=2048,
            backend=self.backend
        )
        public_key = private_key.public_key()
        
        private_der = private_key.private_bytes(
            encoding=serialization.Encoding.DER,
            format=serialization.PrivateFormat.PKCS8,
            encryption_algorithm=serialization.NoEncryption()
        )
        
        public_der = public_key.public_bytes(
            encoding=serialization.Encoding.DER,
            format=serialization.PublicFormat.SubjectPublicKeyInfo
        )
        
        return (
            base64.b64encode(private_der).decode("utf-8"),
            base64.b64encode(public_der).decode("utf-8")
        )
    
    def decrypt_dek_with_private_key(self, encrypted_dek_b64: str, private_key_b64: str) -> bytes:
        """Decrypt DEK with private key"""
        key_bytes = base64.b64decode(private_key_b64)
        
        try:
            private_key = serialization.load_pem_private_key(
                key_bytes, password=None, backend=self.backend
            )
        except:
            private_key = serialization.load_der_private_key(
                key_bytes, password=None, backend=self.backend
            )
        
        encrypted_dek = base64.b64decode(encrypted_dek_b64)
        
        dek = private_key.decrypt(
            encrypted_dek,
            padding.OAEP(
                mgf=padding.MGF1(algorithm=hashes.SHA256()),
                algorithm=hashes.SHA256(),
                label=None
            )
        )
        
        return dek

medical_encryption_manager = MedicalEncryptionManager()