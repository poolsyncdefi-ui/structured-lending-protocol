// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "@openzeppelin/contracts/access/Ownable.sol";
import "@chainlink/contracts/src/v0.8/interfaces/AggregatorV3Interface.sol";

contract BondingCurveV2 is Ownable {
    // Structure de paramètres de courbe
    struct CurveParameters {
        uint256 baseRate;
        uint256 slope;
        uint256 inflectionPoint;
        uint256 maxRate;
        uint256 minRate;
        uint256 utilizationOptimal;
        uint256 kink1;
        uint256 kink2;
        uint256 volatilityAdjustment;
    }
    
    // Types de courbes
    enum CurveType {
        LINEAR,
        EXPONENTIAL,
        LOGARITHMIC,
        PIECEWISE,
        DYNAMIC_ADJUSTING
    }
    
    // Données historiques pour analyse
    struct HistoricalData {
        uint256 timestamp;
        uint256 averageInterestRate;
        uint256 totalVolume;
        uint256 defaultRate;
        uint256 utilizationRate;
    }
    
    // Variables d'état
    CurveParameters public curveParams;
    CurveType public currentCurveType;
    
    mapping(uint256 => HistoricalData) public historicalData;
    uint256 public historicalDataCount;
    
    // Oracles
    AggregatorV3Interface public volatilityOracle;
    AggregatorV3Interface public interestRateOracle;
    
    // Événements
    event CurveParametersUpdated(
        uint256 baseRate,
        uint256 slope,
        uint256 inflectionPoint,
        CurveType curveType
    );
    
    event InterestRateCalculated(
        uint256 amount,
        uint256 riskScore,
        uint256 utilization,
        uint256 interestRate,
        CurveType curveTypeUsed
    );
    
    constructor() {
        // Paramètres par défaut pour une courbe piecewise
        curveParams = CurveParameters({
            baseRate: 300, // 3%
            slope: 50,
            inflectionPoint: 5000, // 50% d'utilisation
            maxRate: 2500, // 25%
            minRate: 100,  // 1%
            utilizationOptimal: 7000, // 70%
            kink1: 4000,   // 40%
            kink2: 8000,   // 80%
            volatilityAdjustment: 1000 // 10%
        });
        
        currentCurveType = CurveType.PIECEWISE;
    }
    
    // Calcul des termes du prêt
    function calculateTerms(
        uint256 amount,
        uint256 riskScore,
        uint256 activeLoans,
        uint256 totalLiquidity
    ) external returns (uint256 trancheId, uint256 interestRate) {
        require(amount > 0, "Amount must be > 0");
        require(riskScore <= 1000, "Invalid risk score");
        
        // Calcul du taux d'utilisation
        uint256 utilizationRate = totalLiquidity > 0 ? 
            (activeLoans * 10000) / totalLiquidity : 0;
        
        // Calcul du taux de base selon la courbe
        uint256 baseInterest = _calculateBaseInterest(utilizationRate);
        
        // Ajustement basé sur le risque
        uint256 riskAdjustment = _calculateRiskAdjustment(riskScore);
        
        // Ajustement basé sur la volatilité du marché
        uint256 volatilityAdjustment = _getVolatilityAdjustment();
        
        // Calcul du taux final
        interestRate = baseInterest + riskAdjustment + volatilityAdjustment;
        
        // Application des limites
        if (interestRate < curveParams.minRate) interestRate = curveParams.minRate;
        if (interestRate > curveParams.maxRate) interestRate = curveParams.maxRate;
        
        // Détermination de la tranche basée sur le risque et le taux
        trancheId = _determineTranche(riskScore, interestRate);
        
        // Enregistrement des données historiques
        _recordHistoricalData(interestRate, amount, utilizationRate);
        
        emit InterestRateCalculated(
            amount,
            riskScore,
            utilizationRate,
            interestRate,
            currentCurveType
        );
        
        return (trancheId, interestRate);
    }
    
    // Calcul de l'intérêt de base selon le type de courbe
    function _calculateBaseInterest(uint256 utilizationRate) private view returns (uint256) {
        if (currentCurveType == CurveType.LINEAR) {
            return _linearCurve(utilizationRate);
        } else if (currentCurveType == CurveType.EXPONENTIAL) {
            return _exponentialCurve(utilizationRate);
        } else if (currentCurveType == CurveType.LOGARITHMIC) {
            return _logarithmicCurve(utilizationRate);
        } else if (currentCurveType == CurveType.PIECEWISE) {
            return _piecewiseCurve(utilizationRate);
        } else {
            return _dynamicAdjustingCurve(utilizationRate);
        }
    }
    
    // Courbe linéaire
    function _linearCurve(uint256 utilizationRate) private view returns (uint256) {
        return curveParams.baseRate + 
            (utilizationRate * curveParams.slope) / 10000;
    }
    
    // Courbe exponentielle
    function _exponentialCurve(uint256 utilizationRate) private view returns (uint256) {
        uint256 exponent = (utilizationRate * 3) / 10000;
        return curveParams.baseRate + 
            (curveParams.slope * (2 ** exponent)) / 100;
    }
    
    // Courbe logarithmique
    function _logarithmicCurve(uint256 utilizationRate) private view returns (uint256) {
        // Approximation logarithmique pour Solidity
        uint256 logValue = 0;
        uint256 temp = utilizationRate;
        
        while (temp >= 1000) {
            logValue += 6908; // ln(10) * 1000
            temp /= 10;
        }
        
        return curveParams.baseRate + 
            (curveParams.slope * logValue) / 10000;
    }
    
    // Courbe piecewise avec kinks
    function _piecewiseCurve(uint256 utilizationRate) private view returns (uint256) {
        if (utilizationRate < curveParams.kink1) {
            // Segment 1: faible pente
            return curveParams.baseRate + 
                (utilizationRate * curveParams.slope) / (curveParams.kink1 * 2);
        } else if (utilizationRate < curveParams.kink2) {
            // Segment 2: pente moyenne
            uint256 base = curveParams.baseRate + 
                (curveParams.kink1 * curveParams.slope) / (curveParams.kink1 * 2);
            return base + 
                ((utilizationRate - curveParams.kink1) * curveParams.slope * 3) / 
                ((curveParams.kink2 - curveParams.kink1) * 2);
        } else {
            // Segment 3: forte pente
            uint256 base = curveParams.baseRate + 
                (curveParams.kink1 * curveParams.slope) / (curveParams.kink1 * 2) +
                ((curveParams.kink2 - curveParams.kink1) * curveParams.slope * 3) / 
                ((curveParams.kink2 - curveParams.kink1) * 2);
            return base + 
                ((utilizationRate - curveParams.kink2) * curveParams.slope * 2) / 
                ((10000 - curveParams.kink2) * 1);
        }
    }
    
    // Courbe à ajustement dynamique
    function _dynamicAdjustingCurve(uint256 utilizationRate) private returns (uint256) {
        // Analyse des données historiques
        uint256 avgDefaultRate = _getAverageDefaultRate();
        uint256 marketVolatility = _getMarketVolatility();
        
        // Ajustement dynamique des paramètres
        if (avgDefaultRate > 500) { // >5%
            curveParams.slope = curveParams.slope * 110 / 100;
            curveParams.baseRate = curveParams.baseRate * 105 / 100;
        } else if (avgDefaultRate < 100) { // <1%
            curveParams.slope = curveParams.slope * 90 / 100;
            if (curveParams.slope < 10) curveParams.slope = 10;
        }
        
        // Ajustement basé sur la volatilité
        if (marketVolatility > 6000) { // >60%
            curveParams.volatilityAdjustment = curveParams.volatilityAdjustment * 120 / 100;
        }
        
        return _piecewiseCurve(utilizationRate);
    }
    
    // Ajustement basé sur le risque
    function _calculateRiskAdjustment(uint256 riskScore) private pure returns (uint256) {
        if (riskScore < 300) {
            return -200; // -2% pour risque très faible
        } else if (riskScore < 500) {
            return -100; // -1% pour risque faible
        } else if (riskScore < 700) {
            return 0;    // Aucun ajustement
        } else if (riskScore < 850) {
            return 300;  // +3% pour risque élevé
        } else {
            return 700;  // +7% pour risque très élevé
        }
    }
    
    // Détermination de la tranche
    function _determineTranche(uint256 riskScore, uint256 interestRate) private pure returns (uint256) {
        if (riskScore < 300 && interestRate < 500) {
            return 0; // Senior tranche
        } else if (riskScore < 600 && interestRate < 1200) {
            return 1; // Mezzanine tranche
        } else if (riskScore < 800 && interestRate < 2000) {
            return 2; // Junior tranche
        } else {
            return 3; // Equity tranche
        }
    }
    
    // Enregistrement des données historiques
    function _recordHistoricalData(
        uint256 interestRate,
        uint256 volume,
        uint256 utilizationRate
    ) private {
        uint256 index = historicalDataCount % 100; // Garder les 100 derniers enregistrements
        
        historicalData[index] = HistoricalData({
            timestamp: block.timestamp,
            averageInterestRate: interestRate,
            totalVolume: volume,
            defaultRate: _getCurrentDefaultRate(),
            utilizationRate: utilizationRate
        });
        
        historicalDataCount++;
    }
    
    // Configuration des oracles
    function setVolatilityOracle(address oracleAddress) external onlyOwner {
        volatilityOracle = AggregatorV3Interface(oracleAddress);
    }
    
    function setInterestRateOracle(address oracleAddress) external onlyOwner {
        interestRateOracle = AggregatorV3Interface(oracleAddress);
    }
    
    // Mise à jour des paramètres de courbe
    function updateCurveParameters(
        uint256 newBaseRate,
        uint256 newSlope,
        uint256 newInflectionPoint,
        uint256 newMaxRate,
        uint256 newMinRate,
        CurveType newCurveType
    ) external onlyOwner {
        require(newBaseRate <= newMaxRate, "Base rate > max rate");
        require(newMinRate <= newBaseRate, "Min rate > base rate");
        require(newSlope > 0, "Slope must be > 0");
        
        curveParams = CurveParameters({
            baseRate: newBaseRate,
            slope: newSlope,
            inflectionPoint: newInflectionPoint,
            maxRate: newMaxRate,
            minRate: newMinRate,
            utilizationOptimal: curveParams.utilizationOptimal,
            kink1: curveParams.kink1,
            kink2: curveParams.kink2,
            volatilityAdjustment: curveParams.volatilityAdjustment
        });
        
        currentCurveType = newCurveType;
        
        emit CurveParametersUpdated(
            newBaseRate,
            newSlope,
            newInflectionPoint,
            newCurveType
        );
    }
    
    // Fonctions de récupération de données
    function _getVolatilityAdjustment() private view returns (uint256) {
        if (address(volatilityOracle) == address(0)) {
            return 0;
        }
        
        try volatilityOracle.latestRoundData() returns (
            uint80,
            int256 answer,
            uint256,
            uint256,
            uint80
        ) {
            uint256 volatility = uint256(answer);
            if (volatility > 5000) { // >50%
                return curveParams.volatilityAdjustment;
            } else if (volatility > 3000) { // >30%
                return curveParams.volatilityAdjustment * 2 / 3;
            }
        } catch {
            return 0;
        }
        
        return 0;
    }
    
    function _getMarketVolatility() private view returns (uint256) {
        // À implémenter: récupération depuis oracle
        return 4000; // 40% par défaut
    }
    
    function _getCurrentDefaultRate() private view returns (uint256) {
        // À implémenter: calcul basé sur les prêts en défaut
        return 250; // 2.5% par défaut
    }
    
    function _getAverageDefaultRate() private view returns (uint256) {
        if (historicalDataCount == 0) return 0;
        
        uint256 sum = 0;
        uint256 count = historicalDataCount > 100 ? 100 : historicalDataCount;
        
        for (uint256 i = 0; i < count; i++) {
            sum += historicalData[i % 100].defaultRate;
        }
        
        return sum / count;
    }
    
    // Getters
    function getCurveParameters() external view returns (
        uint256 baseRate,
        uint256 slope,
        uint256 inflectionPoint,
        uint256 maxRate,
        uint256 minRate,
        CurveType curveType
    ) {
        return (
            curveParams.baseRate,
            curveParams.slope,
            curveParams.inflectionPoint,
            curveParams.maxRate,
            curveParams.minRate,
            currentCurveType
        );
    }
    
    function getHistoricalStats() external view returns (
        uint256 avgInterestRate,
        uint256 totalVolume,
        uint256 avgDefaultRate,
        uint256 currentUtilization
    ) {
        if (historicalDataCount == 0) return (0, 0, 0, 0);
        
        uint256 interestSum = 0;
        uint256 volumeSum = 0;
        uint256 defaultSum = 0;
        uint256 count = historicalDataCount > 100 ? 100 : historicalDataCount;
        
        for (uint256 i = 0; i < count; i++) {
            HistoricalData memory data = historicalData[i % 100];
            interestSum += data.averageInterestRate;
            volumeSum += data.totalVolume;
            defaultSum += data.defaultRate;
        }
        
        return (
            interestSum / count,
            volumeSum,
            defaultSum / count,
            historicalData[(historicalDataCount - 1) % 100].utilizationRate
        );
    }
}