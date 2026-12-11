// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

/**
 * @title MedicalRecords
 * @dev Smart contract for storing medical record hashes on blockchain
 * Provides immutable audit trail for medical records
 */
contract MedicalRecords {
    struct Record {
        string fileHash;
        string patientId;
        uint256 timestamp;
        bool exists;
    }
    
    mapping(string => Record) public records;
    string[] public recordHashes;
    
    event RecordAdded(string indexed fileHash, string patientId, uint256 timestamp);
    
    /**
     * @dev Add a new medical record hash to the blockchain
     * @param _fileHash SHA-256 hash of the medical record file
     * @param _patientId Tourist/Patient ID (DTID)
     */
    function addRecord(string memory _fileHash, string memory _patientId) public {
        require(!records[_fileHash].exists, "Record already exists");
        require(bytes(_fileHash).length > 0, "File hash cannot be empty");
        require(bytes(_patientId).length > 0, "Patient ID cannot be empty");
        
        records[_fileHash] = Record({
            fileHash: _fileHash,
            patientId: _patientId,
            timestamp: block.timestamp,
            exists: true
        });
        
        recordHashes.push(_fileHash);
        
        emit RecordAdded(_fileHash, _patientId, block.timestamp);
    }
    
    /**
     * @dev Get record details by file hash
     * @param _fileHash The hash of the record to retrieve
     * @return patientId The patient ID
     * @return timestamp The timestamp when record was added
     */
    function getRecord(string memory _fileHash) public view returns (string memory, uint256) {
        require(records[_fileHash].exists, "Record does not exist");
        
        Record memory record = records[_fileHash];
        return (record.patientId, record.timestamp);
    }
    
    /**
     * @dev Check if a record exists
     * @param _fileHash The hash to check
     * @return bool True if record exists
     */
    function recordExists(string memory _fileHash) public view returns (bool) {
        return records[_fileHash].exists;
    }
    
    /**
     * @dev Get total number of records stored
     * @return uint256 Total count of records
     */
    function getTotalRecords() public view returns (uint256) {
        return recordHashes.length;
    }
    
    /**
     * @dev Get record hash by index
     * @param _index Index in the recordHashes array
     * @return string The file hash at that index
     */
    function getRecordHashByIndex(uint256 _index) public view returns (string memory) {
        require(_index < recordHashes.length, "Index out of bounds");
        return recordHashes[_index];
    }
}