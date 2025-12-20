// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "./AccessController.sol";

contract DynamicTranche {
    // Structure de tranche
    struct Tranche {
        uint256 id;
        string name;
        uint256 riskLevel; // 0-1000
        uint256 targetAllocation;
        uint256 currentAllocation;
        uint256 interestRateRangeMin;
        uint256 interestRateRangeMax;
        uint256 performanceFee;
        uint256 defaultRate;
        uint256 totalProfits;
        uint256 totalLosses;
        bool isActive;
    }
    
    // Structures pour la répartition
    struct InvestorAllocation {
        address investor;
        uint256 trancheId;
        uint256 amount;
        uint256 sharePercentage;
    }
    
    // Données des tranches
    Tranche[] public tranches;
    mapping(uint256 => InvestorAllocation[]) public trancheInvestors;
    mapping(address => uint256[]) public investorTranches;
    
    // Paramètres
    uint256 public totalTrancheAllocation;
    uint256 public rebalancingThreshold = 10; // 10%
    uint256 public lastRebalancing;
    
    AccessController public accessController;
    
    // Événements
    event TrancheCreated(
        uint256 indexed trancheId,
        string name,
        uint256 riskLevel,
        uint256 targetAllocation
    );
    
    event AllocationAdjusted(
        uint256 indexed trancheId,
        uint256 oldAllocation,
        uint256 newAllocation,
        uint256 timestamp
    );
    
    event ProfitDistributed(
        uint256 indexed trancheId,
        uint256 profitAmount,
        uint256 feeAmount,
        uint256 timestamp
    );
    
    event LossDistributed(
        uint256 indexed trancheId,
        uint256 lossAmount,
        uint256 timestamp
    );
    
    constructor(address _accessController) {
        accessController = AccessController(_accessController);
        
        // Initialisation des tranches par défaut
        _createInitialTranches();
    }
    
    // Création des tranches initiales
    function _createInitialTranches() private {
        // Tranche Senior (faible risque)
        tranches.push(Tranche({
            id: 0,
            name: "Senior",
            riskLevel: 200,
            targetAllocation: 4000, // 40%
            currentAllocation: 0,
            interestRateRangeMin: 300, // 3%
            interestRateRangeMax: 700, // 7%
            performanceFee: 1000, // 10%
            defaultRate: 0,
            totalProfits: 0,
            totalLosses: 0,
            isActive: true
        }));
        
        // Tranche Mezzanine (risque moyen)
        tranches.push(Tranche({
            id: 1,
            name: "Mezzanine",
            riskLevel: 500,
            targetAllocation: 3000, // 30%
            currentAllocation: 0,
            interestRateRangeMin: 700, // 7%
            interestRateRangeMax: 1200, // 12%
            performanceFee: 1500, // 15%
            defaultRate: 0,
            totalProfits: 0,
            totalLosses: 0,
            isActive: true
        }));
        
        // Tranche Junior (haut risque)
        tranches.push(Tranche({
            id: 2,
            name: "Junior",
            riskLevel: 800,
            targetAllocation: 2000, // 20%
            currentAllocation: 0,
            interestRateRangeMin: 1200, // 12%
            interestRateRangeMax: 2000, // 20%
            performanceFee: 2000, // 20%
            defaultRate: 0,
            totalProfits: 0,
            totalLosses: 0,
            isActive: true
        }));
        
        // Tranche Equity (très haut risque)
        tranches.push(Tranche({
            id: 3,
            name: "Equity",
            riskLevel: 950,
            targetAllocation: 1000, // 10%
            currentAllocation: 0,
            interestRateRangeMin: 2000, // 20%
            interestRateRangeMax: 3500, // 35%
            performanceFee: 2500, // 25%
            defaultRate: 0,
            totalProfits: 0,
            totalLosses: 0,
            isActive: true
        }));
    }
    
    // Ajustement dynamique de l'allocation
    function adjustTrancheAllocation(
        uint256 trancheId,
        uint256 loanAmount,
        uint256 riskScore
    ) external returns (uint256) {
        require(trancheId < tranches.length, "Invalid tranche");
        require(tranches[trancheId].isActive, "Tranche inactive");
        
        Tranche storage tranche = tranches[trancheId];
        
        // Vérifier si la tranche correspond au risque
        if (riskScore < tranche.riskLevel - 100 || riskScore > tranche.riskLevel + 100) {
            // Trouver une tranche plus appropriée
            trancheId = _findBestTranche(riskScore);
            tranche = tranches[trancheId];
        }
        
        // Mettre à jour l'allocation
        uint256 oldAllocation = tranche.currentAllocation;
        tranche.currentAllocation += loanAmount;
        totalTrancheAllocation += loanAmount;
        
        // Vérifier le rééquilibrage
        _checkRebalancing();
        
        emit AllocationAdjusted(
            trancheId,
            oldAllocation,
            tranche.currentAllocation,
            block.timestamp
        );
        
        return trancheId;
    }
    
    // Distribution des profits
    function distributeProfit(
        uint256 trancheId,
        uint256 principal,
        uint256 profit
    ) external {
        require(trancheId < tranches.length, "Invalid tranche");
        
        Tranche storage tranche = tranches[trancheId];
        
        // Calcul des frais de performance
        uint256 feeAmount = (profit * tranche.performanceFee) / 10000;
        uint256 netProfit = profit - feeAmount;
        
        // Mise à jour des totaux
        tranche.totalProfits += netProfit;
        
        // Distribution aux investisseurs proportionnellement
        _distributeToInvestors(trancheId, principal, netProfit, false);
        
        emit ProfitDistributed(trancheId, profit, feeAmount, block.timestamp);
    }
    
    // Distribution des pertes
    function distributeLoss(uint256 trancheId, uint256 lossAmount) external {
        require(trancheId < tranches.length, "Invalid tranche");
        
        Tranche storage tranche = tranches[trancheId];
        
        // Mise à jour du taux de défaut
        tranche.totalLosses += lossAmount;
        tranche.defaultRate = (tranche.totalLosses * 10000) / 
            (tranche.totalProfits + tranche.totalLosses + 1);
        
        // Répartition des pertes
        _distributeToInvestors(trancheId, 0, lossAmount, true);
        
        // Ajustement du risque de la tranche
        _adjustTrancheRisk(trancheId);
        
        emit LossDistributed(trancheId, lossAmount, block.timestamp);
    }
    
    // Fonctions internes
    function _findBestTranche(uint256 riskScore) private view returns (uint256) {
        uint256 bestTrancheId = 0;
        uint256 smallestDiff = type(uint256).max;
        
        for (uint256 i = 0; i < tranches.length; i++) {
            if (!tranches[i].isActive) continue;
            
            uint256 diff = riskScore > tranches[i].riskLevel ? 
                riskScore - tranches[i].riskLevel : 
                tranches[i].riskLevel - riskScore;
            
            if (diff < smallestDiff) {
                smallestDiff = diff;
                bestTrancheId = i;
            }
        }
        
        return bestTrancheId;
    }
    
    function _checkRebalancing() private {
        uint256 timeSinceRebalancing = block.timestamp - lastRebalancing;
        
        if (timeSinceRebalancing >= 7 days) {
            _rebalanceTranches();
            lastRebalancing = block.timestamp;
        }
    }
    
    function _rebalanceTranches() private {
        for (uint256 i = 0; i < tranches.length; i++) {
            Tranche storage tranche = tranches[i];
            
            uint256 currentPercentage = (tranche.currentAllocation * 10000) / 
                (totalTrancheAllocation + 1);
            
            if (currentPercentage > tranche.targetAllocation + rebalancingThreshold * 100 ||
                currentPercentage < tranche.targetAllocation - rebalancingThreshold * 100) {
                
                // Ajustement nécessaire
                uint256 targetAmount = (totalTrancheAllocation * tranche.targetAllocation) / 10000;
                
                if (tranche.currentAllocation > targetAmount) {
                    // Déplacer l'excédent vers d'autres tranches
                    uint256 excess = tranche.currentAllocation - targetAmount;
                    _redistributeExcess(i, excess);
                } else {
                    // Récupérer des fonds d'autres tranches
                    uint256 deficit = targetAmount - tranche.currentAllocation;
                    _coverDeficit(i, deficit);
                }
            }
        }
    }
    
    function _distributeToInvestors(
        uint256 trancheId,
        uint256 principal,
        uint256 amount,
        bool isLoss
    ) private {
        InvestorAllocation[] storage investors = trancheInvestors[trancheId];
        
        for (uint256 i = 0; i < investors.length; i++) {
            InvestorAllocation storage allocation = investors[i];
            
            uint256 share = (amount * allocation.sharePercentage) / 10000;
            
            if (isLoss) {
                // Réduire l'allocation de l'investisseur
                allocation.amount = allocation.amount > share ? 
                    allocation.amount - share : 0;
            } else {
                // Ajouter le profit (le principal est déjà dans allocation.amount)
                allocation.amount += share;
            }
        }
    }
    
    function _adjustTrancheRisk(uint256 trancheId) private {
        Tranche storage tranche = tranches[trancheId];
        
        // Ajustement basé sur la performance récente
        if (tranche.defaultRate > 500) { // >5%
            tranche.riskLevel = tranche.riskLevel * 105 / 100;
            if (tranche.riskLevel > 950) tranche.riskLevel = 950;
            
            // Ajustement des taux d'intérêt
            tranche.interestRateRangeMin = tranche.interestRateRangeMin * 110 / 100;
            tranche.interestRateRangeMax = tranche.interestRateRangeMax * 110 / 100;
        } else if (tranche.defaultRate < 100) { // <1%
            tranche.riskLevel = tranche.riskLevel * 95 / 100;
            if (tranche.riskLevel < 100) tranche.riskLevel = 100;
            
            // Ajustement des taux d'intérêt
            tranche.interestRateRangeMin = tranche.interestRateRangeMin * 95 / 100;
            tranche.interestRateRangeMax = tranche.interestRateRangeMax * 95 / 100;
        }
    }
    
    // Placeholders pour fonctions de redistribution
    function _redistributeExcess(uint256 trancheId, uint256 excess) private {
        // À implémenter
    }
    
    function _coverDeficit(uint256 trancheId, uint256 deficit) private {
        // À implémenter
    }
    
    // Getters
    function getTrancheCount() external view returns (uint256) {
        return tranches.length;
    }
    
    function getTrancheDetails(uint256 trancheId) external view returns (
        string memory name,
        uint256 riskLevel,
        uint256 currentAllocation,
        uint256 defaultRate,
        uint256 totalProfits,
        uint256 totalLosses,
        bool isActive
    ) {
        require(trancheId < tranches.length, "Invalid tranche");
        
        Tranche memory tranche = tranches[trancheId];
        return (
            tranche.name,
            tranche.riskLevel,
            tranche.currentAllocation,
            tranche.defaultRate,
            tranche.totalProfits,
            tranche.totalLosses,
            tranche.isActive
        );
    }
}