// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "@chainlink/contracts/src/v0.8/interfaces/AggregatorV3Interface.sol";
import "./OracleAdapter.sol";
import "./KYCRegistry.sol";

contract RiskEngineV2 {
    // Structures de données
    struct RiskProfile {
        uint256 creditScore;
        uint256 collateralRatio;
        uint256 repaymentHistory;
        uint256 activityScore;
        uint256 socialProofScore;
        uint256 lastUpdated;
    }
    
    struct MarketConditions {
        uint256 volatilityIndex;
        uint256 liquidityIndex;
        uint256 defaultRate;
        uint256 interestRateEnvironment;
    }
    
    // Données en temps réel
    mapping(address => RiskProfile) public riskProfiles;
    mapping(address => uint256[]) public historicalScores;
    
    // Oracles et adaptateurs
    OracleAdapter public oracleAdapter;
    KYCRegistry public kycRegistry;
    
    // Paramètres de risque configurables
    uint256 public baseRiskThreshold = 500;
    uint256 public volatilityWeight = 30;
    uint256 public collateralWeight = 25;
    uint256 public reputationWeight = 20;
    uint256 public marketWeight = 15;
    uint256 public socialProofWeight = 10;
    
    // Événements
    event RiskScoreCalculated(
        address indexed borrower,
        uint256 score,
        uint256 componentsHash,
        uint256 timestamp
    );
    
    constructor(address _oracleAdapter, address _kycRegistry) {
        oracleAdapter = OracleAdapter(_oracleAdapter);
        kycRegistry = KYCRegistry(_kycRegistry);
    }
    
    // Calcul du score de risque principal
    function calculateRiskScore(
        address borrower,
        uint256 loanAmount,
        uint256 duration,
        address collateralToken,
        uint256 collateralAmount,
        bytes memory additionalData
    ) external returns (uint256) {
        require(kycRegistry.isVerified(borrower), "KYC verification required");
        
        // 1. Score de crédit de base
        uint256 creditComponent = _calculateCreditScore(borrower);
        
        // 2. Analyse du collatéral
        uint256 collateralComponent = _calculateCollateralScore(
            collateralToken,
            collateralAmount,
            loanAmount
        );
        
        // 3. Historique de remboursement
        uint256 historyComponent = _calculateHistoryScore(borrower);
        
        // 4. Conditions de marché
        uint256 marketComponent = _calculateMarketScore();
        
        // 5. Preuve sociale (données on-chain)
        uint256 socialComponent = _calculateSocialProof(borrower, additionalData);
        
        // Calcul du score final pondéré
        uint256 riskScore = (
            creditComponent * volatilityWeight +
            collateralComponent * collateralWeight +
            historyComponent * reputationWeight +
            marketComponent * marketWeight +
            socialComponent * socialProofWeight
        ) / 100;
        
        // Normalisation (0-1000)
        riskScore = _normalizeScore(riskScore);
        
        // Mise à jour du profil
        riskProfiles[borrower] = RiskProfile({
            creditScore: creditComponent,
            collateralRatio: collateralComponent,
            repaymentHistory: historyComponent,
            activityScore: socialComponent,
            socialProofScore: socialComponent,
            lastUpdated: block.timestamp
        });
        
        historicalScores[borrower].push(riskScore);
        
        emit RiskScoreCalculated(
            borrower,
            riskScore,
            uint256(keccak256(abi.encodePacked(
                creditComponent,
                collateralComponent,
                historyComponent,
                marketComponent,
                socialComponent
            ))),
            block.timestamp
        );
        
        return riskScore;
    }
    
    // Fonctions de calcul des composants
    function _calculateCreditScore(address borrower) private view returns (uint256) {
        // Intégration avec des oracles de crédit externes
        (bool success, bytes memory data) = address(oracleAdapter).staticcall(
            abi.encodeWithSignature("getCreditData(address)", borrower)
        );
        
        if (success) {
            (uint256 externalScore, ) = abi.decode(data, (uint256, uint256));
            return externalScore;
        }
        
        // Fallback: score basé sur l'activité on-chain
        return _calculateOnChainScore(borrower);
    }
    
    function _calculateCollateralScore(
        address collateralToken,
        uint256 collateralAmount,
        uint256 loanAmount
    ) private returns (uint256) {
        // Prix en temps réel via oracle
        uint256 collateralValue = oracleAdapter.getValueInUSD(
            collateralToken,
            collateralAmount
        );
        
        uint256 loanValue = oracleAdapter.getValueInUSD(
            address(0), // Native token
            loanAmount
        );
        
        uint256 ratio = (collateralValue * 1000) / loanValue;
        
        // Score basé sur le ratio LTV
        if (ratio >= 1500) return 900; // >150% LTV
        if (ratio >= 1300) return 800; // >130% LTV
        if (ratio >= 1100) return 700; // >110% LTV
        if (ratio >= 900) return 600;  // >90% LTV
        if (ratio >= 700) return 500;  // >70% LTV
        if (ratio >= 500) return 400;  // >50% LTV
        return 300; // <50% LTV
    }
    
    function _calculateHistoryScore(address borrower) private view returns (uint256) {
        // À implémenter: analyse de l'historique on-chain
        // Pour l'instant, retourne une valeur par défaut
        return 500;
    }
    
    function _calculateMarketScore() private returns (uint256) {
        // Conditions de marché en temps réel
        MarketConditions memory conditions = _getMarketConditions();
        
        uint256 marketScore = 500; // Base
        
        // Ajustement basé sur la volatilité
        if (conditions.volatilityIndex > 70) marketScore -= 200;
        else if (conditions.volatilityIndex > 50) marketScore -= 100;
        else if (conditions.volatilityIndex < 20) marketScore += 100;
        
        // Ajustement basé sur la liquidité
        if (conditions.liquidityIndex < 30) marketScore -= 150;
        else if (conditions.liquidityIndex > 80) marketScore += 100;
        
        // Ajustement basé sur le taux de défaut
        if (conditions.defaultRate > 10) marketScore -= 200;
        else if (conditions.defaultRate < 2) marketScore += 100;
        
        return _normalizeComponent(marketScore);
    }
    
    function _calculateSocialProof(address borrower, bytes memory data) private pure returns (uint256) {
        // Analyse des données sociales (à étendre)
        // Pour l'instant, retourne une valeur basée sur la longueur des données
        return bytes(data).length > 100 ? 700 : 500;
    }
    
    // Mise à jour de la réputation
    function updateReputation(address user, bool repaidSuccessfully, uint256 amount) external {
        RiskProfile storage profile = riskProfiles[user];
        
        if (repaidSuccessfully) {
            profile.repaymentHistory += (amount / 1e18); // Augmente basé sur le montant
            if (profile.repaymentHistory > 1000) profile.repaymentHistory = 1000;
        } else {
            profile.repaymentHistory = profile.repaymentHistory > 200 ? 
                profile.repaymentHistory - 200 : 0;
        }
        
        profile.lastUpdated = block.timestamp;
    }
    
    // Fonctions utilitaires
    function _normalizeScore(uint256 score) private pure returns (uint256) {
        if (score > 1000) return 1000;
        if (score < 0) return 0;
        return score;
    }
    
    function _normalizeComponent(uint256 component) private pure returns (uint256) {
        if (component > 1000) return 1000;
        if (component < 0) return 0;
        return component;
    }
    
    function _getMarketConditions() private returns (MarketConditions memory) {
        // Récupération des données de marché via oracle
        return MarketConditions({
            volatilityIndex: oracleAdapter.getVolatilityIndex(),
            liquidityIndex: oracleAdapter.getLiquidityIndex(),
            defaultRate: oracleAdapter.getDefaultRate(),
            interestRateEnvironment: oracleAdapter.getInterestRate()
        });
    }
    
    function _calculateOnChainScore(address borrower) private view returns (uint256) {
        // Score basique basé sur l'âge du wallet et le solde
        uint256 accountAge = (block.timestamp - _getFirstTransaction(borrower)) / 1 days;
        uint256 balanceScore = _getBalanceScore(borrower);
        
        return (accountAge * 2 + balanceScore) / 3;
    }
    
    // Getters
    function getHistoricalScores(address borrower) external view returns (uint256[] memory) {
        return historicalScores[borrower];
    }
    
    function getRiskProfile(address borrower) external view returns (
        uint256 creditScore,
        uint256 collateralRatio,
        uint256 repaymentHistory,
        uint256 activityScore,
        uint256 lastUpdated
    ) {
        RiskProfile memory profile = riskProfiles[borrower];
        return (
            profile.creditScore,
            profile.collateralRatio,
            profile.repaymentHistory,
            profile.activityScore,
            profile.lastUpdated
        );
    }
    
    // Fonctions de placeholder (à implémenter)
    function _getFirstTransaction(address) private pure returns (uint256) {
        return 1609459200; // 1er janvier 2021
    }
    
    function _getBalanceScore(address) private pure returns (uint256) {
        return 500;
    }
}