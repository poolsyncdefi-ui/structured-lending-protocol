// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/utils/structs/EnumerableSet.sol";

/**
 * @title SpecialOfferManager - Gestionnaire d'offres promotionnelles
 * @notice Crée et gère des offres spéciales sur les pools de prêt
 */
contract SpecialOfferManager is Ownable {
    using EnumerableSet for EnumerableSet.UintSet;
    
    enum OfferType {
        FLASH,              // Offre éclair (24-48h)
        SEASONAL,           # Offre saisonnière
        THEMATIC,           # Offre thématique
        FIRST_TIME_BORROWER, // Nouvel emprunteur
        VOLUME_BONUS,       # Bonus volume
        STAGNANT_POOL       # Pool stagnant
    }
    
    struct SpecialOffer {
        uint256 offerId;
        OfferType offerType;
        string name;
        string description;
        uint256 bonusRate;           // Bonus en points de base
        uint256 startTime;
        uint256 endTime;
        uint256 maxTotalBonus;       // Plafond total du bonus
        uint256 allocatedBonus;      // Bonus déjà alloué
        uint256[] eligiblePoolIds;   // Pools éligibles
        address createdBy;
        bool isActive;
        uint256 createdAt;
    }
    
    // Offres actives
    mapping(uint256 => SpecialOffer) public offers;
    EnumerableSet.UintSet private activeOfferIds;
    
    // Compteur
    uint256 public nextOfferId;
    
    // Paramètres
    uint256 public maxBonusRate = 500; // 5% max
    uint256 public minOfferDuration = 1 hours;
    uint256 public maxOfferDuration = 30 days;
    
    // Événements
    event OfferCreated(uint256 indexed offerId, OfferType offerType, uint256 bonusRate);
    event OfferApplied(uint256 indexed poolId, uint256 offerId, uint256 bonusRate);
    event OfferEnded(uint256 indexed offerId, uint256 totalAllocated);
    
    constructor() {
        // Création d'une offre exemple
        _createExampleOffers();
    }
    
    /**
     * @notice Crée une nouvelle offre spéciale
     */
    function createOffer(
        OfferType offerType,
        string memory name,
        string memory description,
        uint256 bonusRate,
        uint256 duration,
        uint256 maxTotalBonus,
        uint256[] memory eligiblePools
    ) external onlyOwner returns (uint256) {
        require(bonusRate <= maxBonusRate, "Bonus rate too high");
        require(duration >= minOfferDuration, "Duration too short");
        require(duration <= maxOfferDuration, "Duration too long");
        
        uint256 offerId = nextOfferId++;
        
        offers[offerId] = SpecialOffer({
            offerId: offerId,
            offerType: offerType,
            name: name,
            description: description,
            bonusRate: bonusRate,
            startTime: block.timestamp,
            endTime: block.timestamp + duration,
            maxTotalBonus: maxTotalBonus,
            allocatedBonus: 0,
            eligiblePoolIds: eligiblePools,
            createdBy: msg.sender,
            isActive: true,
            createdAt: block.timestamp
        });
        
        activeOfferIds.add(offerId);
        
        emit OfferCreated(offerId, offerType, bonusRate);
        return offerId;
    }
    
    /**
     * @notice Vérifie si un pool a une offre active
     */
    function getActiveOfferForPool(uint256 poolId) external view returns (
        bool hasOffer,
        uint256 offerId,
        uint256 bonusRate,
        uint256 endTime
    ) {
        for (uint256 i = 0; i < activeOfferIds.length(); i++) {
            uint256 id = activeOfferIds.at(i);
            SpecialOffer storage offer = offers[id];
            
            if (!offer.isActive || block.timestamp > offer.endTime) {
                continue;
            }
            
            // Vérifier si le pool est éligible
            if (_isPoolEligible(offer, poolId)) {
                return (true, id, offer.bonusRate, offer.endTime);
            }
        }
        
        return (false, 0, 0, 0);
    }
    
    /**
     * @notice Récupère les détails d'une offre
     */
    function getOfferDetails(uint256 offerId) external view returns (
        uint256 bonusRate,
        uint256 endTime
    ) {
        SpecialOffer storage offer = offers[offerId];
        require(offer.isActive, "Offer not active");
        
        return (offer.bonusRate, offer.endTime);
    }
    
    /**
     * @notice Applique une offre à un pool (consomme du bonus)
     */
    function applyOfferToPool(uint256 offerId, uint256 poolId, uint256 bonusAmount) external {
        require(msg.sender == owner() || tx.origin == owner(), "Not authorized");
        
        SpecialOffer storage offer = offers[offerId];
        require(offer.isActive, "Offer not active");
        require(block.timestamp <= offer.endTime, "Offer expired");
        require(_isPoolEligible(offer, poolId), "Pool not eligible");
        require(offer.allocatedBonus + bonusAmount <= offer.maxTotalBonus, "Max bonus exceeded");
        
        offer.allocatedBonus += bonusAmount;
        
        emit OfferApplied(poolId, offerId, bonusAmount);
        
        // Vérifier si l'offre est épuisée
        if (offer.allocatedBonus >= offer.maxTotalBonus) {
            _endOffer(offerId);
        }
    }
    
    /**
     * @notice Crée automatiquement une offre pour un pool stagnant
     */
    function createStagnantPoolOffer(uint256 poolId, uint256 daysStagnant) external onlyOwner returns (uint256) {
        require(daysStagnant >= 7, "Not stagnant enough");
        
        // Calcul du bonus basé sur la stagnation
        uint256 bonusRate = 100 + (daysStagnant * 10); // 1% + 0.1% par jour
        
        if (bonusRate > maxBonusRate) {
            bonusRate = maxBonusRate;
        }
        
        uint256[] memory eligiblePools = new uint256[](1);
        eligiblePools[0] = poolId;
        
        return createOffer(
            OfferType.STAGNANT_POOL,
            "Boost Stagnant Pool",
            "Special offer for stagnant pool",
            bonusRate,
            7 days, // Durée d'une semaine
            bonusRate * 10000, // Plafond arbitraire
            eligiblePools
        );
    }
    
    /**
     * @notice Vérifie et termine les offres expirées
     */
    function checkAndEndExpiredOffers() external {
        for (uint256 i = 0; i < activeOfferIds.length(); i++) {
            uint256 offerId = activeOfferIds.at(i);
            SpecialOffer storage offer = offers[offerId];
            
            if (block.timestamp > offer.endTime) {
                _endOffer(offerId);
            }
        }
    }
    
    // ============ FONCTIONS INTERNES ============
    
    function _isPoolEligible(SpecialOffer memory offer, uint256 poolId) internal pure returns (bool) {
        // Si aucun pool spécifique, tous sont éligibles
        if (offer.eligiblePoolIds.length == 0) {
            return true;
        }
        
        // Vérifier si le pool est dans la liste
        for (uint256 i = 0; i < offer.eligiblePoolIds.length; i++) {
            if (offer.eligiblePoolIds[i] == poolId) {
                return true;
            }
        }
        
        return false;
    }
    
    function _endOffer(uint256 offerId) internal {
        SpecialOffer storage offer = offers[offerId];
        offer.isActive = false;
        activeOfferIds.remove(offerId);
        
        emit OfferEnded(offerId, offer.allocatedBonus);
    }
    
    function _createExampleOffers() internal {
        // Offre éclair exemple
        uint256[] memory emptyPools;
        
        createOffer(
            OfferType.FLASH,
            "Black Friday Flash Sale",
            "Special bonus for Black Friday",
            200, // 2%
            48 hours,
            20000 * 10**18, // 20,000 en bonus max
            emptyPools // Tous les pools éligibles
        );
        
        // Offre thématique exemple
        uint256[] memory greenPools = new uint256[](3);
        greenPools[0] = 1;
        greenPools[1] = 2;
        greenPools[2] = 3;
        
        createOffer(
            OfferType.THEMATIC,
            "Green Energy Week",
            "Bonus for ecological projects",
            150, // 1.5%
            7 days,
            10000 * 10**18,
            greenPools
        );
    }
    
    // ============ FONCTIONS ADMIN ============
    
    function updateBonusLimits(uint256 _maxBonusRate) external onlyOwner {
        require(_maxBonusRate <= 1000, "Max 10%");
        maxBonusRate = _maxBonusRate;
    }
    
    function updateDurationLimits(uint256 minDuration, uint256 maxDuration) external onlyOwner {
        require(minDuration < maxDuration, "Invalid durations");
        minOfferDuration = minDuration;
        maxOfferDuration = maxDuration;
    }
    
    function getActiveOffers() external view returns (uint256[] memory) {
        return activeOfferIds.values();
    }
    
    function getOffer(uint256 offerId) external view returns (SpecialOffer memory) {
        return offers[offerId];
    }
}