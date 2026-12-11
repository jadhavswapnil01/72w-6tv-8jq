
/*!40101 SET @OLD_CHARACTER_SET_CLIENT=@@CHARACTER_SET_CLIENT */;
/*!40101 SET @OLD_CHARACTER_SET_RESULTS=@@CHARACTER_SET_RESULTS */;
/*!40101 SET @OLD_COLLATION_CONNECTION=@@COLLATION_CONNECTION */;
/*!50503 SET NAMES utf8mb4 */;
/*!40103 SET @OLD_TIME_ZONE=@@TIME_ZONE */;
/*!40103 SET TIME_ZONE='+00:00' */;
/*!40014 SET @OLD_UNIQUE_CHECKS=@@UNIQUE_CHECKS, UNIQUE_CHECKS=0 */;
/*!40014 SET @OLD_FOREIGN_KEY_CHECKS=@@FOREIGN_KEY_CHECKS, FOREIGN_KEY_CHECKS=0 */;
/*!40101 SET @OLD_SQL_MODE=@@SQL_MODE, SQL_MODE='NO_AUTO_VALUE_ON_ZERO' */;
/*!40111 SET @OLD_SQL_NOTES=@@SQL_NOTES, SQL_NOTES=0 */;
DROP TABLE IF EXISTS `access_logs`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `access_logs` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `token_id` varchar(64) NOT NULL,
  `accessor_address` varchar(42) NOT NULL,
  `accessor_name` varchar(255) DEFAULT NULL,
  `fields_requested` text NOT NULL COMMENT 'Comma-separated field names',
  `access_granted` tinyint(1) DEFAULT '1',
  `reason_denied` text,
  `timestamp` bigint NOT NULL,
  `tx_hash` varchar(66) DEFAULT NULL COMMENT 'Blockchain transaction hash',
  `ip_address` varchar(45) DEFAULT NULL,
  `user_agent` text,
  `notes` text,
  PRIMARY KEY (`id`),
  KEY `idx_token_access` (`token_id`,`timestamp`),
  KEY `idx_accessor` (`accessor_address`,`timestamp`),
  KEY `idx_timestamp` (`timestamp`),
  CONSTRAINT `access_logs_ibfk_1` FOREIGN KEY (`token_id`) REFERENCES `tourists` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `alerts`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `alerts` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `tourist_id` varchar(64) NOT NULL,
  `alert_type` enum('GEO','ANOMALY','SOS','MANUAL','LOW_BATTERY','OFFLINE','INACTIVITY','FALL_DETECTED','DEVIATION') NOT NULL,
  `severity` enum('LOW','MEDIUM','HIGH','CRITICAL') DEFAULT 'MEDIUM',
  `title` varchar(255) NOT NULL,
  `description` text,
  `status` enum('ACTIVE','ACKNOWLEDGED','RESOLVED','FALSE_POSITIVE','AWAITING_RESPONSE') DEFAULT 'ACTIVE',
  `location_lat` decimal(10,7) DEFAULT NULL,
  `location_lon` decimal(10,7) DEFAULT NULL,
  `evidence_hash` varchar(128) DEFAULT NULL COMMENT 'Hash of evidence stored on-chain',
  `assigned_unit` varchar(128) DEFAULT NULL,
  `assigned_at` bigint DEFAULT NULL,
  `live_session_id` varchar(64) DEFAULT NULL,
  `created_at` bigint NOT NULL,
  `acknowledged_at` bigint DEFAULT NULL,
  `resolved_at` bigint DEFAULT NULL,
  `extra_data` json DEFAULT NULL COMMENT 'Additional alert-specific data',
  PRIMARY KEY (`id`),
  KEY `idx_tourist_alerts` (`tourist_id`,`created_at`),
  KEY `idx_status` (`status`),
  KEY `idx_type_severity` (`alert_type`,`severity`),
  KEY `idx_live_session` (`live_session_id`),
  CONSTRAINT `alerts_ibfk_1` FOREIGN KEY (`tourist_id`) REFERENCES `tourists` (`id`) ON DELETE CASCADE,
  CONSTRAINT `alerts_ibfk_2` FOREIGN KEY (`live_session_id`) REFERENCES `live_share_sessions` (`id`) ON DELETE SET NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `anomaly_events`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `anomaly_events` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `alert_id` bigint NOT NULL,
  `tourist_id` varchar(64) NOT NULL,
  `anomaly_type` enum('INACTIVITY','FALL_DETECTED','GEOFENCE_STAY','ROUTE_DEVIATION') NOT NULL,
  `confidence_score` float DEFAULT NULL,
  `triggering_data` json DEFAULT NULL COMMENT 'Snapshot of sensor data that caused the alert',
  `created_at` bigint NOT NULL,
  PRIMARY KEY (`id`),
  KEY `idx_tourist_anomaly` (`tourist_id`,`anomaly_type`),
  KEY `idx_created` (`created_at`),
  KEY `alert_id` (`alert_id`),
  CONSTRAINT `anomaly_events_ibfk_1` FOREIGN KEY (`alert_id`) REFERENCES `alerts` (`id`) ON DELETE CASCADE,
  CONSTRAINT `anomaly_events_ibfk_2` FOREIGN KEY (`tourist_id`) REFERENCES `tourists` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `authorities`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `authorities` (
  `eth_address` varchar(42) NOT NULL COMMENT 'Ethereum address (checksummed)',
  `name` varchar(255) NOT NULL,
  `role` enum('POLICE','FOREST','MEDICAL','RESCUE','ADMIN') NOT NULL,
  `region` varchar(128) DEFAULT NULL COMMENT 'Jurisdiction area',
  `department` varchar(255) DEFAULT NULL,
  `contact_info` json DEFAULT NULL,
  `permissions` json DEFAULT NULL COMMENT 'Specific data access permissions',
  `status` enum('ACTIVE','SUSPENDED','REVOKED') DEFAULT 'ACTIVE',
  `added_by` varchar(42) DEFAULT NULL,
  `added_at` bigint NOT NULL,
  `last_active` bigint DEFAULT NULL,
  `notes` text,
  PRIMARY KEY (`eth_address`),
  KEY `idx_role_region` (`role`,`region`),
  KEY `idx_status` (`status`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `authority_alerts`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `authority_alerts` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `title` varchar(500) NOT NULL,
  `description` text,
  `city` varchar(100) NOT NULL,
  `alert_type` enum('MANUAL','NEWS','INCIDENT','WARNING','ADVISORY') NOT NULL DEFAULT 'MANUAL',
  `severity` enum('LOW','MEDIUM','HIGH','CRITICAL') NOT NULL DEFAULT 'MEDIUM',
  `severity_score` float DEFAULT NULL COMMENT 'AI-calculated severity score (0.0-1.0)',
  `radius` int NOT NULL DEFAULT '100' COMMENT 'Alert radius in meters',
  `lat` decimal(10,7) DEFAULT NULL COMMENT 'Latitude of alert center',
  `lng` decimal(10,7) DEFAULT NULL COMMENT 'Longitude of alert center',
  `created_by_address` varchar(42) NOT NULL COMMENT 'Authority Ethereum address',
  `created_by_name` varchar(255) DEFAULT NULL COMMENT 'Authority name for display',
  `source_url` varchar(500) DEFAULT NULL COMMENT 'Source URL for news alerts',
  `ai_reasoning` text COMMENT 'AI-generated reasoning for alert',
  `affected_areas` text COMMENT 'Comma-separated list of affected areas',
  `created_at` bigint NOT NULL,
  `expires_at` bigint DEFAULT NULL COMMENT 'Null = never expires',
  `is_active` tinyint(1) DEFAULT '1' COMMENT 'Manual deactivation flag',
  PRIMARY KEY (`id`),
  KEY `idx_city` (`city`),
  KEY `idx_severity` (`severity`),
  KEY `idx_alert_type` (`alert_type`),
  KEY `idx_created_by` (`created_by_address`),
  KEY `idx_created_at` (`created_at`),
  KEY `idx_expires_at` (`expires_at`),
  KEY `idx_active` (`is_active`),
  KEY `idx_city_active_expires` (`city`,`is_active`,`expires_at`),
  KEY `idx_location` (`lat`,`lng`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='Authority-created alerts and news submissions';
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `call_attempts`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `call_attempts` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `alert_id` bigint NOT NULL,
  `phone_number` varchar(20) NOT NULL,
  `attempt_ts` bigint NOT NULL,
  `result` enum('CONNECTED','NO_ANSWER','BUSY','FAILED') NOT NULL,
  `provider_log_id` varchar(128) DEFAULT NULL,
  PRIMARY KEY (`id`),
  KEY `idx_alert` (`alert_id`),
  KEY `idx_result` (`result`),
  CONSTRAINT `call_attempts_ibfk_1` FOREIGN KEY (`alert_id`) REFERENCES `alerts` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `cell_contributions`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `cell_contributions` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `cell_key` varchar(128) NOT NULL,
  `lat` float NOT NULL,
  `lon` float NOT NULL,
  `accuracy_m` float NOT NULL,
  `cohort` smallint NOT NULL,
  `at_ms` bigint NOT NULL,
  PRIMARY KEY (`id`),
  KEY `idx_cell_contrib_key` (`cell_key`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `cell_towers`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `cell_towers` (
  `key` varchar(128) NOT NULL,
  `lat` float NOT NULL,
  `lon` float NOT NULL,
  `accuracy_m` float NOT NULL,
  `samples` int NOT NULL,
  `source` varchar(32) NOT NULL,
  `updated_at` bigint NOT NULL,
  `radio` varchar(8) DEFAULT NULL,
  `range_m` double DEFAULT NULL,
  PRIMARY KEY (`key`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `chat_conversations`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `chat_conversations` (
  `id` varchar(64) NOT NULL,
  `kind` varchar(8) NOT NULL COMMENT 'group | direct',
  `group_id` varchar(64) DEFAULT NULL,
  `created_at` bigint NOT NULL,
  `last_message_at` bigint DEFAULT NULL,
  PRIMARY KEY (`id`),
  KEY `ix_chat_conversations_group_id` (`group_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `chat_media`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `chat_media` (
  `id` varchar(36) NOT NULL,
  `conversation_id` varchar(64) NOT NULL,
  `owner_id` varchar(64) NOT NULL,
  `mime` varchar(64) NOT NULL,
  `size` int NOT NULL,
  `created_at` bigint NOT NULL,
  PRIMARY KEY (`id`),
  KEY `ix_chat_media_conversation_id` (`conversation_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `chat_messages`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `chat_messages` (
  `id` varchar(36) NOT NULL COMMENT 'client UUID, so a resend is not a second message',
  `conversation_id` varchar(64) NOT NULL,
  `sender_id` varchar(64) NOT NULL COMMENT 'a tourist id, or "saarthi"',
  `kind` varchar(8) NOT NULL COMMENT 'text | voice | ai | system',
  `body` text,
  `media_id` varchar(36) DEFAULT NULL,
  `duration_ms` int DEFAULT NULL COMMENT 'voice note length',
  `waveform` varchar(64) DEFAULT NULL COMMENT 'voice note levels, base64 (one byte per bar)',
  `reply_to` varchar(36) DEFAULT NULL,
  `origin` varchar(10) NOT NULL COMMENT 'online | mesh | local_ai',
  `created_at` bigint NOT NULL COMMENT 'sender''s clock (ms)',
  `received_at` bigint NOT NULL,
  PRIMARY KEY (`id`),
  KEY `idx_chat_message_time` (`conversation_id`,`created_at`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `chat_participants`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `chat_participants` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `conversation_id` varchar(64) NOT NULL,
  `tourist_id` varchar(64) NOT NULL,
  `last_read_at` bigint NOT NULL COMMENT 'created_at of the newest message read',
  PRIMARY KEY (`id`),
  UNIQUE KEY `uq_chat_participant` (`conversation_id`,`tourist_id`),
  KEY `idx_chat_participant_tourist` (`tourist_id`),
  CONSTRAINT `chat_participants_ibfk_1` FOREIGN KEY (`tourist_id`) REFERENCES `tourists` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `chat_receipts`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `chat_receipts` (
  `message_id` varchar(36) NOT NULL,
  `member_id` varchar(64) NOT NULL,
  `state` varchar(16) NOT NULL,
  `updated_at` bigint NOT NULL,
  PRIMARY KEY (`message_id`,`member_id`),
  KEY `idx_chat_receipt_message` (`message_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `city_knowledge_bases`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `city_knowledge_bases` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `city_name` varchar(100) NOT NULL,
  `city_name_normalized` varchar(100) NOT NULL COMMENT 'Lowercase normalized city name',
  `file_path` varchar(512) NOT NULL COMMENT 'Relative path to JSON file',
  `file_size_bytes` bigint DEFAULT NULL,
  `version` int DEFAULT '1',
  `description` text,
  `metadata` json DEFAULT NULL COMMENT 'Additional metadata about KB',
  `created_at` bigint NOT NULL,
  `updated_at` bigint NOT NULL,
  `created_by` varchar(128) DEFAULT NULL,
  `is_active` tinyint(1) DEFAULT '1',
  PRIMARY KEY (`id`),
  UNIQUE KEY `unique_city_kb` (`city_name_normalized`),
  KEY `idx_city_name` (`city_name_normalized`),
  KEY `idx_active` (`is_active`),
  KEY `idx_updated_at` (`updated_at`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='City knowledge base file tracking';
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `city_vector_databases`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `city_vector_databases` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `city_name` varchar(100) NOT NULL,
  `city_name_normalized` varchar(100) NOT NULL,
  `vdb_file_path` varchar(512) NOT NULL,
  `vdb_file_size_bytes` bigint DEFAULT NULL,
  `vector_count` int DEFAULT NULL,
  `embedder_model` varchar(50) NOT NULL DEFAULT 'gecko_512_quant',
  `created_at` bigint NOT NULL,
  `is_active` tinyint(1) DEFAULT '1',
  `uploaded_by` varchar(128) DEFAULT NULL,
  PRIMARY KEY (`id`),
  UNIQUE KEY `unique_city_vdb` (`city_name_normalized`),
  KEY `idx_vdb_active` (`is_active`),
  KEY `idx_vdb_created` (`created_at`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='Pre-vectorized knowledge bases contributed by mobile devices';
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `dashboard_sessions`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `dashboard_sessions` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `authority_address` varchar(42) NOT NULL,
  `session_token` varchar(255) NOT NULL,
  `ip_address` varchar(45) DEFAULT NULL,
  `logged_in_at` bigint NOT NULL,
  `last_activity` bigint NOT NULL,
  `logged_out_at` bigint DEFAULT NULL,
  PRIMARY KEY (`id`),
  KEY `idx_authority` (`authority_address`),
  KEY `idx_session` (`session_token`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `email_codes`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `email_codes` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `email_hash` varchar(64) NOT NULL COMMENT 'peppered sha256 of the normalized email',
  `purpose` enum('REGISTRATION','LOGIN','PASSWORD_RESET') NOT NULL,
  `code_hash` varchar(64) NOT NULL COMMENT 'sha256 of the code',
  `attempts` int NOT NULL,
  `created_at` bigint NOT NULL,
  `expires_at` bigint NOT NULL,
  PRIMARY KEY (`id`),
  UNIQUE KEY `uq_email_codes_email_purpose` (`email_hash`,`purpose`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `emergency_access_logs`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `emergency_access_logs` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `authority_address` varchar(42) NOT NULL,
  `tourist_id` varchar(64) NOT NULL,
  `access_method` varchar(50) NOT NULL COMMENT 'photo_match, dtid_direct, ble_hash',
  `search_photo_hash` varchar(64) DEFAULT NULL,
  `match_confidence` float DEFAULT NULL,
  `reason` text NOT NULL,
  `accessed_at` bigint NOT NULL,
  `ip_address` varchar(45) DEFAULT NULL,
  `medical_records_accessed` tinyint(1) DEFAULT '0',
  `profile_data_accessed` tinyint(1) DEFAULT '0',
  PRIMARY KEY (`id`),
  KEY `idx_tourist_emergency` (`tourist_id`,`accessed_at`),
  KEY `idx_authority_emergency` (`authority_address`,`accessed_at`),
  CONSTRAINT `emergency_access_logs_ibfk_1` FOREIGN KEY (`tourist_id`) REFERENCES `tourists` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `emergency_contacts`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `emergency_contacts` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `tourist_id` varchar(64) NOT NULL,
  `contact_name` varchar(255) NOT NULL,
  `contact_relationship` varchar(100) DEFAULT NULL,
  `phone_number` varchar(20) NOT NULL,
  `email` varchar(255) DEFAULT NULL,
  `priority_order` int DEFAULT '1' COMMENT '1=primary, 2=secondary, etc',
  `active` tinyint(1) DEFAULT '1',
  `created_at` bigint NOT NULL,
  `updated_at` bigint DEFAULT NULL,
  PRIMARY KEY (`id`),
  KEY `idx_tourist_priority` (`tourist_id`,`priority_order`),
  CONSTRAINT `emergency_contacts_ibfk_1` FOREIGN KEY (`tourist_id`) REFERENCES `tourists` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `entities`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `entities` (
  `id` varchar(64) NOT NULL,
  `type` enum('HOTEL','TAXI_OPERATOR','GUIDE','RESTAURANT','SHOP') NOT NULL,
  `name` varchar(255) NOT NULL,
  `lat` decimal(10,7) NOT NULL,
  `lon` decimal(10,7) NOT NULL,
  `contact_info` json DEFAULT NULL,
  `verification_status` enum('PENDING','VERIFIED','REJECTED') DEFAULT 'PENDING',
  `verification_tier` enum('BRONZE','SILVER','GOLD') DEFAULT 'BRONZE',
  `last_verified_at` bigint DEFAULT NULL,
  `onchain_tx_hash` varchar(66) DEFAULT NULL,
  `created_at` bigint NOT NULL,
  PRIMARY KEY (`id`),
  KEY `idx_type_status` (`type`,`verification_status`),
  KEY `idx_location` (`lat`,`lon`),
  KEY `idx_verification` (`verification_status`,`verification_tier`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `entity_ratings`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `entity_ratings` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `entity_id` varchar(64) NOT NULL,
  `tourist_id` varchar(64) NOT NULL,
  `rating` int NOT NULL COMMENT '1-5 stars',
  `comment` text,
  `created_at` bigint NOT NULL,
  PRIMARY KEY (`id`),
  UNIQUE KEY `unique_tourist_entity` (`tourist_id`,`entity_id`),
  KEY `idx_entity_rating` (`entity_id`,`rating`),
  CONSTRAINT `entity_ratings_ibfk_1` FOREIGN KEY (`entity_id`) REFERENCES `entities` (`id`) ON DELETE CASCADE,
  CONSTRAINT `entity_ratings_ibfk_2` FOREIGN KEY (`tourist_id`) REFERENCES `tourists` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `evidence`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `evidence` (
  `id` varchar(64) NOT NULL,
  `alert_id` bigint NOT NULL,
  `media_type` enum('AUDIO','VIDEO','IMAGE') NOT NULL,
  `storage_path` varchar(512) NOT NULL COMMENT 'Encrypted path in S3/local storage',
  `sha256_hash` char(64) NOT NULL,
  `tx_hash` varchar(66) DEFAULT NULL COMMENT 'On-chain transaction hash for immutability',
  `uploaded` tinyint(1) DEFAULT '0',
  `file_size` bigint DEFAULT NULL,
  `duration_seconds` int DEFAULT NULL,
  `created_at` bigint NOT NULL,
  `user_id` varchar(64) DEFAULT NULL,
  PRIMARY KEY (`id`),
  KEY `idx_alert` (`alert_id`),
  KEY `idx_uploaded` (`uploaded`),
  KEY `idx_created` (`created_at`),
  KEY `fk_evidence_user` (`user_id`),
  CONSTRAINT `evidence_ibfk_1` FOREIGN KEY (`alert_id`) REFERENCES `alerts` (`id`) ON DELETE CASCADE,
  CONSTRAINT `fk_evidence_user` FOREIGN KEY (`user_id`) REFERENCES `tourists` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `geofences`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `geofences` (
  `id` int NOT NULL AUTO_INCREMENT,
  `name` varchar(255) NOT NULL,
  `description` text,
  `geometry` json NOT NULL COMMENT 'Polygon coordinates or center+radius',
  `geometry_type` enum('POLYGON','CIRCLE') DEFAULT 'POLYGON',
  `risk_level` enum('LOW','MEDIUM','HIGH','RESTRICTED') DEFAULT 'MEDIUM',
  `active` tinyint(1) DEFAULT '1',
  `created_by` varchar(128) NOT NULL,
  `region` varchar(128) DEFAULT NULL,
  `expires_at` bigint DEFAULT NULL,
  `created_at` bigint NOT NULL,
  `updated_at` bigint DEFAULT NULL,
  PRIMARY KEY (`id`),
  KEY `idx_active` (`active`),
  KEY `idx_risk_level` (`risk_level`),
  KEY `idx_region` (`region`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `group_invites`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `group_invites` (
  `id` varchar(64) NOT NULL,
  `group_id` varchar(64) NOT NULL,
  `invite_token` varchar(32) NOT NULL,
  `issued_by_id` varchar(64) NOT NULL,
  `created_at` bigint NOT NULL,
  `expires_at` bigint NOT NULL,
  `used_at` bigint DEFAULT NULL,
  `used_by_id` varchar(64) DEFAULT NULL,
  PRIMARY KEY (`id`),
  UNIQUE KEY `invite_token` (`invite_token`),
  KEY `idx_token` (`invite_token`),
  KEY `idx_expires` (`expires_at`),
  KEY `group_id` (`group_id`),
  KEY `issued_by_id` (`issued_by_id`),
  KEY `used_by_id` (`used_by_id`),
  CONSTRAINT `group_invites_ibfk_1` FOREIGN KEY (`group_id`) REFERENCES `tourist_groups` (`id`) ON DELETE CASCADE,
  CONSTRAINT `group_invites_ibfk_2` FOREIGN KEY (`issued_by_id`) REFERENCES `tourists` (`id`) ON DELETE CASCADE,
  CONSTRAINT `group_invites_ibfk_3` FOREIGN KEY (`used_by_id`) REFERENCES `tourists` (`id`) ON DELETE SET NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `group_keys`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `group_keys` (
  `group_id` varchar(64) NOT NULL,
  `key` varchar(32) NOT NULL,
  `version` int NOT NULL,
  `rotated_at` bigint NOT NULL,
  `history` json DEFAULT NULL COMMENT 'older key versions kept for offline members',
  PRIMARY KEY (`group_id`),
  CONSTRAINT `group_keys_ibfk_1` FOREIGN KEY (`group_id`) REFERENCES `tourist_groups` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `group_members`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `group_members` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `group_id` varchar(64) NOT NULL,
  `tourist_id` varchar(64) NOT NULL,
  `role` enum('ADMIN','MEMBER') DEFAULT 'MEMBER',
  `joined_at` bigint NOT NULL,
  `display_name` varchar(255) DEFAULT NULL,
  PRIMARY KEY (`id`),
  UNIQUE KEY `unique_group_member` (`group_id`,`tourist_id`),
  KEY `idx_tourist_groups` (`tourist_id`),
  CONSTRAINT `group_members_ibfk_1` FOREIGN KEY (`group_id`) REFERENCES `tourist_groups` (`id`) ON DELETE CASCADE,
  CONSTRAINT `group_members_ibfk_2` FOREIGN KEY (`tourist_id`) REFERENCES `tourists` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `health_profiles`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `health_profiles` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `tourist_id` varchar(64) NOT NULL,
  `health_profile_json` json NOT NULL COMMENT 'Structured health data for safety calculations',
  `source_file_hash` varchar(64) DEFAULT NULL COMMENT 'Hash of medical document that generated/updated this profile',
  `llm_analysis_version` varchar(20) DEFAULT 'v1.0' COMMENT 'Version of LLM extraction used',
  `created_at` bigint NOT NULL,
  `updated_at` bigint NOT NULL,
  PRIMARY KEY (`id`),
  UNIQUE KEY `unique_tourist_health_profile` (`tourist_id`),
  KEY `idx_tourist` (`tourist_id`),
  KEY `idx_updated_at` (`updated_at`),
  KEY `idx_health_profile_source` (`source_file_hash`),
  CONSTRAINT `fk_health_profile_tourist` FOREIGN KEY (`tourist_id`) REFERENCES `tourists` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `heatmap_aggregates`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `heatmap_aggregates` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `grid_cell_id` varchar(32) NOT NULL COMMENT 'H3 hex ID or geohash',
  `time_bucket` varchar(16) NOT NULL COMMENT 'Format: YYYY-MM-DD-HH or YYYY-MM-DD',
  `bucket_type` enum('HOURLY','DAILY','WEEKLY') DEFAULT 'HOURLY',
  `tourist_count` int DEFAULT '0',
  `total_samples` int DEFAULT '0',
  `avg_density` float DEFAULT '0',
  `risk_events` int DEFAULT '0',
  `last_updated` bigint NOT NULL,
  `extra_data` json DEFAULT NULL,
  PRIMARY KEY (`id`),
  UNIQUE KEY `unique_cell_bucket` (`grid_cell_id`,`time_bucket`,`bucket_type`),
  KEY `idx_time_bucket` (`time_bucket`),
  KEY `idx_grid_cell` (`grid_cell_id`),
  KEY `idx_last_updated` (`last_updated`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `live_share_sessions`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `live_share_sessions` (
  `id` varchar(64) NOT NULL,
  `tourist_id` varchar(64) NOT NULL,
  `sampling_rate_seconds` int DEFAULT '5',
  `shared_with` json NOT NULL COMMENT '{"groups": ["grp-uuid-123"], "authorities": ["POLICE"]}',
  `status` enum('ACTIVE','ENDED') DEFAULT 'ACTIVE',
  `start_ts` bigint NOT NULL,
  `end_ts` bigint DEFAULT NULL,
  PRIMARY KEY (`id`),
  KEY `idx_tourist_active` (`tourist_id`,`status`),
  KEY `idx_status_start` (`status`,`start_ts`),
  CONSTRAINT `live_share_sessions_ibfk_1` FOREIGN KEY (`tourist_id`) REFERENCES `tourists` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `localities`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `localities` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `name` varchar(200) NOT NULL,
  `lat` float NOT NULL,
  `lon` float NOT NULL,
  `admin1` varchar(80) DEFAULT NULL,
  `admin2` varchar(80) DEFAULT NULL,
  `population` int NOT NULL,
  `feature` varchar(10) DEFAULT NULL,
  PRIMARY KEY (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `location_samples`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `location_samples` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `tourist_id` varchar(64) NOT NULL,
  `timestamp` bigint NOT NULL COMMENT 'Epoch milliseconds',
  `lat` decimal(10,7) NOT NULL,
  `lon` decimal(10,7) NOT NULL,
  `accuracy` int DEFAULT NULL COMMENT 'GPS accuracy in meters',
  `speed` float DEFAULT NULL COMMENT 'Speed in m/s',
  `bearing` float DEFAULT NULL COMMENT 'Direction in degrees',
  `altitude` float DEFAULT NULL,
  `battery_level` int DEFAULT NULL COMMENT 'Battery 0-100%',
  `network_type` varchar(32) DEFAULT NULL COMMENT 'wifi/cell/none',
  `sample_source` enum('GPS','FUSED','SIGNIFICANT_CHANGE','MANUAL') DEFAULT 'GPS',
  `uploaded` tinyint(1) DEFAULT '0',
  `encrypted` tinyint(1) DEFAULT '0' COMMENT 'If storing as encrypted blob',
  `created_at` bigint NOT NULL,
  `live_session_id` varchar(64) DEFAULT NULL COMMENT 'Identifier for a live tracking session',
  PRIMARY KEY (`id`),
  KEY `idx_tourist_time` (`tourist_id`,`timestamp`),
  KEY `idx_location` (`lat`,`lon`),
  KEY `idx_uploaded` (`uploaded`),
  KEY `idx_live_session` (`live_session_id`),
  CONSTRAINT `location_samples_ibfk_1` FOREIGN KEY (`tourist_id`) REFERENCES `tourists` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `medical_access_tokens`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `medical_access_tokens` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `token` varchar(36) NOT NULL,
  `bundle_id` varchar(36) DEFAULT NULL,
  `file_hash` varchar(64) DEFAULT NULL,
  `tourist_id` varchar(64) NOT NULL,
  `token_type` varchar(10) DEFAULT 'single' COMMENT 'single or bundle',
  `temp_private_key` text,
  `expires_at` bigint NOT NULL,
  `is_used` tinyint(1) DEFAULT '0',
  `used_at` bigint DEFAULT NULL,
  `created_by` varchar(100) DEFAULT NULL,
  `accessed_by` varchar(100) DEFAULT NULL,
  `access_ip` varchar(45) DEFAULT NULL,
  `user_agent` text,
  `created_at` bigint NOT NULL,
  PRIMARY KEY (`id`),
  UNIQUE KEY `token` (`token`),
  KEY `idx_bundle_id` (`bundle_id`),
  KEY `idx_file_hash` (`file_hash`),
  KEY `idx_tourist_id` (`tourist_id`),
  KEY `idx_expires_at` (`expires_at`),
  KEY `idx_medical_tokens_created_at` (`created_at`),
  CONSTRAINT `fk_medical_tokens_bundle` FOREIGN KEY (`bundle_id`) REFERENCES `medical_sharing_bundles` (`bundle_id`) ON DELETE CASCADE,
  CONSTRAINT `fk_medical_tokens_record` FOREIGN KEY (`file_hash`) REFERENCES `medical_records` (`file_hash`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `medical_analysis_progress`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `medical_analysis_progress` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `file_hash` varchar(64) NOT NULL,
  `tourist_id` varchar(64) NOT NULL,
  `stage` varchar(50) NOT NULL COMMENT 'uploading, extracting_text, analyzing, comparing, storing',
  `progress_percentage` int DEFAULT '0',
  `status_message` varchar(255) DEFAULT NULL,
  `started_at` bigint NOT NULL,
  `updated_at` bigint NOT NULL,
  `completed_at` bigint DEFAULT NULL,
  PRIMARY KEY (`id`),
  KEY `idx_file_hash` (`file_hash`),
  KEY `idx_tourist_id` (`tourist_id`),
  CONSTRAINT `fk_analysis_progress_tourist` FOREIGN KEY (`tourist_id`) REFERENCES `tourists` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `medical_audit_log`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `medical_audit_log` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `action` varchar(50) NOT NULL,
  `tourist_id` varchar(64) DEFAULT NULL,
  `file_hash` varchar(64) DEFAULT NULL,
  `bundle_id` varchar(36) DEFAULT NULL,
  `token` varchar(36) DEFAULT NULL,
  `authority_address` varchar(42) DEFAULT NULL COMMENT 'For emergency access',
  `ip_address` varchar(45) DEFAULT NULL,
  `user_agent` text,
  `details` json DEFAULT NULL,
  `success` tinyint(1) DEFAULT '1',
  `error_message` text,
  `timestamp` bigint NOT NULL,
  PRIMARY KEY (`id`),
  KEY `idx_action` (`action`),
  KEY `idx_tourist_id` (`tourist_id`),
  KEY `idx_timestamp` (`timestamp`),
  KEY `idx_authority` (`authority_address`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `medical_comparisons`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `medical_comparisons` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `tourist_id` varchar(64) NOT NULL,
  `current_file_hash` varchar(64) NOT NULL,
  `compared_with_hashes` json NOT NULL COMMENT 'Array of previous file hashes compared',
  `comparison_results` json NOT NULL COMMENT 'Trends, changes, interactions found',
  `risk_flags` json DEFAULT NULL COMMENT 'Any concerning patterns detected',
  `recommendations` json DEFAULT NULL COMMENT 'Suggested actions based on comparison',
  `created_at` bigint NOT NULL,
  PRIMARY KEY (`id`),
  KEY `idx_tourist_comparison` (`tourist_id`,`created_at`),
  KEY `idx_current_file` (`current_file_hash`),
  CONSTRAINT `fk_comparison_tourist` FOREIGN KEY (`tourist_id`) REFERENCES `tourists` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `medical_records`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `medical_records` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `file_hash` varchar(64) NOT NULL,
  `filename` varchar(255) NOT NULL,
  `tourist_id` varchar(64) NOT NULL,
  `ipfs_cid` varchar(255) NOT NULL,
  `encrypted_dek` text NOT NULL,
  `file_size` int DEFAULT NULL,
  `record_type` varchar(50) DEFAULT NULL COMMENT 'prescription, lab_report, x_ray, etc.',
  `detected_type` varchar(50) DEFAULT NULL,
  `confidence_score` float DEFAULT '0',
  `anomalies` json DEFAULT NULL,
  `blockchain_tx` varchar(66) DEFAULT NULL,
  `upload_date` datetime DEFAULT CURRENT_TIMESTAMP,
  `created_at` bigint NOT NULL,
  `updated_at` bigint DEFAULT NULL,
  `analysis_for_patient` json DEFAULT NULL COMMENT 'Simple explanation for patient',
  `analysis_for_doctor` json DEFAULT NULL COMMENT 'Technical medical analysis',
  `medication_history` json DEFAULT NULL COMMENT 'Info affecting future medications',
  `analysis_status` varchar(20) DEFAULT 'pending' COMMENT 'pending, processing, completed, failed',
  `analysis_error` text,
  `analyzed_at` bigint DEFAULT NULL,
  `file_type` varchar(50) DEFAULT NULL COMMENT 'pdf, image, docx, doc, etc',
  `extracted_text` longtext COMMENT 'Raw extracted text for searchability',
  `comparison_id` bigint DEFAULT NULL COMMENT 'Link to comparison analysis',
  PRIMARY KEY (`id`),
  UNIQUE KEY `file_hash` (`file_hash`),
  KEY `idx_tourist_id` (`tourist_id`),
  KEY `idx_upload_date` (`upload_date`),
  KEY `idx_record_type` (`record_type`),
  KEY `idx_medical_records_created_at` (`created_at`),
  KEY `idx_analysis_status` (`analysis_status`),
  KEY `idx_file_type` (`file_type`),
  KEY `fk_comparison` (`comparison_id`),
  CONSTRAINT `fk_medical_records_tourist` FOREIGN KEY (`tourist_id`) REFERENCES `tourists` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `medical_shared_deks`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `medical_shared_deks` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `file_hash` varchar(64) NOT NULL,
  `tourist_id` varchar(64) NOT NULL,
  `encrypted_dek` text NOT NULL COMMENT 'Re-encrypted with temp public key',
  `created_at` bigint NOT NULL,
  PRIMARY KEY (`id`),
  KEY `idx_file_hash` (`file_hash`),
  KEY `idx_tourist_id` (`tourist_id`),
  KEY `idx_file_tourist` (`file_hash`,`tourist_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `medical_sharing_bundles`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `medical_sharing_bundles` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `bundle_id` varchar(36) NOT NULL,
  `tourist_id` varchar(64) NOT NULL,
  `bundle_name` varchar(255) DEFAULT NULL,
  `record_hashes` json NOT NULL,
  `temp_public_key` text NOT NULL,
  `qr_code_data` text,
  `expires_at` bigint NOT NULL,
  `is_active` tinyint(1) DEFAULT '1',
  `created_at` bigint NOT NULL,
  PRIMARY KEY (`id`),
  UNIQUE KEY `bundle_id` (`bundle_id`),
  KEY `idx_tourist_id` (`tourist_id`),
  KEY `idx_expires_at` (`expires_at`),
  KEY `idx_is_active` (`is_active`),
  KEY `idx_medical_bundles_created_at` (`created_at`),
  CONSTRAINT `fk_medical_bundles_tourist` FOREIGN KEY (`tourist_id`) REFERENCES `tourists` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `medication_interactions`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `medication_interactions` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `tourist_id` varchar(64) NOT NULL,
  `medication_name` varchar(255) NOT NULL,
  `source_file_hash` varchar(64) NOT NULL,
  `extracted_at` bigint NOT NULL,
  `dosage` varchar(100) DEFAULT NULL,
  `frequency` varchar(100) DEFAULT NULL,
  `is_active` tinyint(1) DEFAULT '1',
  PRIMARY KEY (`id`),
  KEY `idx_tourist_medication` (`tourist_id`,`medication_name`),
  KEY `idx_source_file` (`source_file_hash`),
  CONSTRAINT `medication_interactions_ibfk_1` FOREIGN KEY (`tourist_id`) REFERENCES `tourists` (`id`) ON DELETE CASCADE,
  CONSTRAINT `medication_interactions_ibfk_2` FOREIGN KEY (`source_file_hash`) REFERENCES `medical_records` (`file_hash`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `mesh_authority`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `mesh_authority` (
  `id` int NOT NULL AUTO_INCREMENT,
  `seed` varchar(64) NOT NULL,
  `created_at` bigint NOT NULL,
  PRIMARY KEY (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `mesh_identities`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `mesh_identities` (
  `tourist_id` varchar(64) NOT NULL,
  `mesh_id` int NOT NULL COMMENT '24-bit id carried in clear in SOS frames',
  `mesh_key` varchar(32) NOT NULL COMMENT 'encrypts/authenticates SOS frames; shared with group members',
  `release_key` varchar(32) NOT NULL COMMENT 'owner+backend only; derives the ACK/CANCEL hash chain',
  `x25519_pub` varchar(64) DEFAULT NULL COMMENT 'base64 X25519 public key for direct-message encryption',
  `created_at` bigint NOT NULL,
  `ed25519_pub` varchar(64) DEFAULT NULL COMMENT 'base64 Ed25519 key that signs mesh chat',
  `keys_at` bigint DEFAULT NULL COMMENT 'when the public keys last changed (ms)',
  PRIMARY KEY (`tourist_id`),
  UNIQUE KEY `ix_mesh_identities_mesh_id` (`mesh_id`),
  CONSTRAINT `mesh_identities_ibfk_1` FOREIGN KEY (`tourist_id`) REFERENCES `tourists` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `mesh_sos_sessions`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `mesh_sos_sessions` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `tourist_id` varchar(64) NOT NULL,
  `sid` varchar(8) NOT NULL,
  `alert_id` bigint DEFAULT NULL,
  `status` varchar(16) NOT NULL COMMENT 'ACTIVE | CANCELLED | RESOLVED',
  `kind` int DEFAULT NULL,
  `last_lat` float DEFAULT NULL,
  `last_lon` float DEFAULT NULL,
  `last_minutes` bigint DEFAULT NULL COMMENT 'owner clock (minutes since epoch) of the newest frame',
  `relay_count` int NOT NULL,
  `created_at` bigint NOT NULL,
  `updated_at` bigint NOT NULL,
  PRIMARY KEY (`id`),
  UNIQUE KEY `uq_mesh_sos_tourist_sid` (`tourist_id`,`sid`),
  KEY `alert_id` (`alert_id`),
  KEY `ix_mesh_sos_sessions_tourist_id` (`tourist_id`),
  KEY `ix_mesh_sos_sessions_sid` (`sid`),
  CONSTRAINT `mesh_sos_sessions_ibfk_1` FOREIGN KEY (`tourist_id`) REFERENCES `tourists` (`id`) ON DELETE CASCADE,
  CONSTRAINT `mesh_sos_sessions_ibfk_2` FOREIGN KEY (`alert_id`) REFERENCES `alerts` (`id`) ON DELETE SET NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `otp_verifications`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `otp_verifications` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `mobile_number` varchar(20) NOT NULL,
  `otp_hash` char(64) NOT NULL COMMENT 'SHA-256 hash of OTP',
  `purpose` enum('REGISTRATION','LOGIN','PASSWORD_RESET') NOT NULL,
  `verified` tinyint(1) DEFAULT '0',
  `attempts` int DEFAULT '0',
  `created_at` bigint NOT NULL,
  `expires_at` bigint NOT NULL,
  `verified_at` bigint DEFAULT NULL,
  PRIMARY KEY (`id`),
  KEY `idx_mobile_purpose` (`mobile_number`,`purpose`),
  KEY `idx_expires_at` (`expires_at`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `patient_allergies`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `patient_allergies` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `tourist_id` varchar(64) NOT NULL,
  `allergen` varchar(255) NOT NULL,
  `source_file_hash` varchar(64) NOT NULL,
  `extracted_at` bigint NOT NULL,
  `severity` varchar(50) DEFAULT NULL,
  `is_active` tinyint(1) DEFAULT '1',
  PRIMARY KEY (`id`),
  KEY `idx_tourist_allergy` (`tourist_id`,`allergen`),
  KEY `source_file_hash` (`source_file_hash`),
  CONSTRAINT `patient_allergies_ibfk_1` FOREIGN KEY (`tourist_id`) REFERENCES `tourists` (`id`) ON DELETE CASCADE,
  CONSTRAINT `patient_allergies_ibfk_2` FOREIGN KEY (`source_file_hash`) REFERENCES `medical_records` (`file_hash`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `patient_conditions`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `patient_conditions` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `tourist_id` varchar(64) NOT NULL,
  `condition_name` varchar(255) NOT NULL,
  `source_file_hash` varchar(64) NOT NULL,
  `extracted_at` bigint NOT NULL,
  `is_active` tinyint(1) DEFAULT '1',
  PRIMARY KEY (`id`),
  KEY `idx_tourist_condition` (`tourist_id`,`condition_name`),
  KEY `source_file_hash` (`source_file_hash`),
  CONSTRAINT `patient_conditions_ibfk_1` FOREIGN KEY (`tourist_id`) REFERENCES `tourists` (`id`) ON DELETE CASCADE,
  CONSTRAINT `patient_conditions_ibfk_2` FOREIGN KEY (`source_file_hash`) REFERENCES `medical_records` (`file_hash`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `place_search_results`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `place_search_results` (
  `place_id` varchar(255) NOT NULL,
  `name` varchar(255) NOT NULL,
  `formatted_address` text NOT NULL,
  `latitude` double NOT NULL,
  `longitude` double NOT NULL,
  `types` text NOT NULL,
  PRIMARY KEY (`place_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `safety_scores`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `safety_scores` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `tourist_id` varchar(64) NOT NULL,
  `score` float NOT NULL COMMENT 'Safety score 0-100',
  `components` json DEFAULT NULL COMMENT 'Breakdown of score factors and weights',
  `calculation_version` varchar(16) DEFAULT 'v1.0',
  `last_updated` bigint NOT NULL,
  `valid_until` bigint DEFAULT NULL,
  PRIMARY KEY (`id`),
  UNIQUE KEY `tourist_id` (`tourist_id`),
  KEY `idx_score` (`score`),
  KEY `idx_last_updated` (`last_updated`),
  CONSTRAINT `safety_scores_ibfk_1` FOREIGN KEY (`tourist_id`) REFERENCES `tourists` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `system_config`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `system_config` (
  `config_key` varchar(128) NOT NULL,
  `config_value` json NOT NULL,
  `description` text,
  `updated_by` varchar(128) DEFAULT NULL,
  `updated_at` bigint NOT NULL,
  PRIMARY KEY (`config_key`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `tourist_groups`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `tourist_groups` (
  `id` varchar(64) NOT NULL,
  `name` varchar(255) NOT NULL,
  `owner_id` varchar(64) NOT NULL,
  `settings` json DEFAULT NULL COMMENT '{"proximity_alert_meters": 50, "auto_share_sos": true}',
  `visibility` enum('PRIVATE','INVITE_ONLY') DEFAULT 'INVITE_ONLY',
  `created_at` bigint NOT NULL,
  `expires_at` bigint DEFAULT NULL,
  `photo_version` bigint DEFAULT NULL COMMENT 'when the group photo last changed (ms)',
  `photo_by` varchar(64) DEFAULT NULL COMMENT 'who set the group photo',
  PRIMARY KEY (`id`),
  KEY `idx_owner` (`owner_id`),
  CONSTRAINT `tourist_groups_ibfk_1` FOREIGN KEY (`owner_id`) REFERENCES `tourists` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `tourists`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `tourists` (
  `id` varchar(64) NOT NULL COMMENT 'DTID token string (e.g., DTID-PRIYA-A4B8)',
  `mobile_hash` char(64) NOT NULL COMMENT 'SHA-256 hash of mobile number with pepper',
  `encrypted_profile` longtext NOT NULL COMMENT 'AES-GCM JSON blob with PII data',
  `profile_dek_wrapped` longtext NOT NULL COMMENT 'Wrapped DEK for decrypting profile',
  `profile_hash` char(64) NOT NULL COMMENT 'SHA-256 of encrypted_profile',
  `pointer` varchar(128) NOT NULL COMMENT 'Chain pointer like local:DTID-xxx',
  `issuer` varchar(128) DEFAULT 'local-issuer',
  `valid_from` bigint NOT NULL,
  `valid_till` bigint NOT NULL,
  `consent` json DEFAULT NULL COMMENT 'Tourist consent settings',
  `status` enum('ACTIVE','SUSPENDED','REVOKED') DEFAULT 'ACTIVE',
  `created_at` bigint NOT NULL,
  `updated_at` bigint DEFAULT NULL,
  `last_login` bigint DEFAULT NULL,
  `fcm_token` varchar(255) DEFAULT NULL COMMENT 'Firebase Cloud Messaging token for push notifications',
  `ble_hash` varchar(16) DEFAULT NULL COMMENT 'Hash derived from BLE identifier or last 6 chars of ID',
  `profile_photo_ipfs_cid` varchar(255) DEFAULT NULL COMMENT 'IPFS CID of profile photo',
  `face_encoding_hash` varchar(64) DEFAULT NULL COMMENT 'Hash of face encoding for privacy',
  `face_encoding_encrypted` text COMMENT 'Encrypted face encoding data',
  `email_hash` varchar(64) DEFAULT NULL COMMENT 'peppered sha256 of the normalized email',
  PRIMARY KEY (`id`),
  UNIQUE KEY `mobile_hash` (`mobile_hash`),
  UNIQUE KEY `email_hash` (`email_hash`),
  KEY `idx_mobile_hash` (`mobile_hash`),
  KEY `idx_valid_period` (`valid_from`,`valid_till`),
  KEY `idx_created_at` (`created_at`),
  KEY `idx_status` (`status`),
  KEY `idx_tourists_ble_hash` (`ble_hash`),
  KEY `idx_tourists_face_encoding` (`face_encoding_hash`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `user_blocks`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `user_blocks` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `blocker_id` varchar(64) NOT NULL,
  `blocked_id` varchar(64) NOT NULL,
  `created_at` bigint NOT NULL,
  PRIMARY KEY (`id`),
  UNIQUE KEY `uq_user_block` (`blocker_id`,`blocked_id`),
  KEY `blocked_id` (`blocked_id`),
  KEY `idx_user_block_blocker` (`blocker_id`),
  CONSTRAINT `user_blocks_ibfk_1` FOREIGN KEY (`blocker_id`) REFERENCES `tourists` (`id`),
  CONSTRAINT `user_blocks_ibfk_2` FOREIGN KEY (`blocked_id`) REFERENCES `tourists` (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `user_reports`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `user_reports` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `reporter_id` varchar(64) NOT NULL,
  `reported_id` varchar(64) NOT NULL,
  `reason` text NOT NULL,
  `conversation_id` varchar(64) DEFAULT NULL,
  `created_at` bigint NOT NULL,
  PRIMARY KEY (`id`),
  KEY `reporter_id` (`reporter_id`),
  KEY `idx_user_report_reported` (`reported_id`),
  CONSTRAINT `user_reports_ibfk_1` FOREIGN KEY (`reporter_id`) REFERENCES `tourists` (`id`),
  CONSTRAINT `user_reports_ibfk_2` FOREIGN KEY (`reported_id`) REFERENCES `tourists` (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
/*!40103 SET TIME_ZONE=@OLD_TIME_ZONE */;

/*!40101 SET SQL_MODE=@OLD_SQL_MODE */;
/*!40014 SET FOREIGN_KEY_CHECKS=@OLD_FOREIGN_KEY_CHECKS */;
/*!40014 SET UNIQUE_CHECKS=@OLD_UNIQUE_CHECKS */;
/*!40101 SET CHARACTER_SET_CLIENT=@OLD_CHARACTER_SET_CLIENT */;
/*!40101 SET CHARACTER_SET_RESULTS=@OLD_CHARACTER_SET_RESULTS */;
/*!40101 SET COLLATION_CONNECTION=@OLD_COLLATION_CONNECTION */;
/*!40111 SET SQL_NOTES=@OLD_SQL_NOTES */;

