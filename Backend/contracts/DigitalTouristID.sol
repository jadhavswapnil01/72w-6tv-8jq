// SPDX-License-Identifier: MIT
pragma solidity ^0.8.17;

contract DigitalTouristID {
    address public owner;
    mapping(address => bool) public issuers;

    struct TouristToken {
        bytes32 dataHash;
        string pointer;
        uint256 validFrom;
        uint256 validTill;
        bool revoked;
    }
    mapping(string => TouristToken) public tokens;

    event Minted(string indexed tokenId, bytes32 dataHash, string pointer, uint256 validFrom, uint256 validTill, address issuer);
    event Revoked(string indexed tokenId, string reason, address issuer);
    event AccessLogged(string indexed tokenId, address indexed accessor, string fields, uint256 timestamp);
    event DataHashUpdated(string indexed tokenId, bytes32 newDataHash, address issuer);

    constructor() {
        owner = msg.sender;
        issuers[msg.sender] = true;
    }

    modifier onlyOwner() {
        require(msg.sender == owner, "Only owner");
        _;
    }

    modifier onlyIssuer() {
        require(issuers[msg.sender], "Not an issuer");
        _;
    }

    function addIssuer(address _issuer) external onlyOwner {
        issuers[_issuer] = true;
    }

    function removeIssuer(address _issuer) external onlyOwner {
        issuers[_issuer] = false;
    }

    function updateDataHash(string calldata tokenId, bytes32 newDataHash) external onlyIssuer {
    require(tokens[tokenId].validFrom != 0, "Token does not exist");
    require(!tokens[tokenId].revoked, "Token is revoked");
    tokens[tokenId].dataHash = newDataHash;
    emit DataHashUpdated(tokenId, newDataHash, msg.sender);
    }
    
    function mintTouristID(
        string calldata tokenId,
        bytes32 dataHash,
        string calldata pointer,
        uint256 validFrom,
        uint256 validTill
    ) external onlyIssuer {
        require(tokens[tokenId].validFrom == 0, "Token already exists");
        require(validTill > validFrom, "Invalid validity period");
        require(validFrom <= block.timestamp + 86400, "Valid from too far in future");
        
        tokens[tokenId] = TouristToken(dataHash, pointer, validFrom, validTill, false);
        emit Minted(tokenId, dataHash, pointer, validFrom, validTill, msg.sender);
    }

    function revokeTouristID(string calldata tokenId, string calldata reason) external onlyIssuer {
        require(tokens[tokenId].validFrom != 0, "Token does not exist");
        tokens[tokenId].revoked = true;
        emit Revoked(tokenId, reason, msg.sender);
    }

    function logAccess(string calldata tokenId, address accessor, string calldata fields) external onlyIssuer {
        require(tokens[tokenId].validFrom != 0, "Token does not exist");
        emit AccessLogged(tokenId, accessor, fields, block.timestamp);
    }

    function getToken(string calldata tokenId) external view returns (bytes32, string memory, uint256, uint256, bool) {
        TouristToken storage t = tokens[tokenId];
        return (t.dataHash, t.pointer, t.validFrom, t.validTill, t.revoked);
    }

    function isTokenValid(string calldata tokenId) external view returns (bool) {
        TouristToken storage t = tokens[tokenId];
        return t.validFrom != 0 && 
               !t.revoked && 
               block.timestamp >= t.validFrom && 
               block.timestamp <= t.validTill;
    }
}