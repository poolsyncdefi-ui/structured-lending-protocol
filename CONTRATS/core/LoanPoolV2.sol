// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/security/ReentrancyGuard.sol";
import "./AccessController.sol";
import "./RiskEngine.sol";
import "./LoanNFT.sol";
import "./InsuranceModule.sol";
import "./BondingCurve.sol";
import "./DynamicTranche.sol";

contract LoanPoolV2 is ReentrancyGuard {
    // Structure de données améliorée
    struct Loan {
        uint256 id;
        address borrower;
        uint256 amount;
        uint256 interestRate;
        uint256 duration;
        uint256 startTime;
        uint256 riskScore;
        uint256 trancheId;
        LoanStatus status;
        InsuranceCoverage insurance;
        bool isSecuritized;
    }
    
    struct InsuranceCoverage {
        bool isInsured;
        uint256 coveragePercentage;
        uint256 premiumPaid;
        address insurer;
    }
    
    enum LoanStatus { PENDING, ACTIVE, DEFAULTED, REPAID, INSURED_PAIDOUT }
    
    // Variables d'état
    mapping(uint256 => Loan) public loans;
    mapping(address => uint256[]) public borrowerLoans;
    mapping(uint256 => uint256) public tranchePerformance;
    
    uint256 public totalLoans;
    uint256 public totalActiveLoans;
    uint256 public totalValueLocked;
    
    // Interfaces des autres contrats
    RiskEngine public riskEngine;
    LoanNFT public loanNFT;
    InsuranceModule public insuranceModule;
    BondingCurve public bondingCurve;
    DynamicTranche public dynamicTranche;
    AccessController public accessController;
    
    // Événements enrichis
    event LoanCreated(
        uint256 indexed loanId,
        address indexed borrower,
        uint256 amount,
        uint256 interestRate,
        uint256 riskScore,
        uint256 trancheId,
        uint256 timestamp
    );
    
    event LoanRepaid(
        uint256 indexed loanId,
        address indexed borrower,
        uint256 amountRepaid,
        uint256 profit,
        uint256 timestamp
    );
    
    event LoanDefaulted(
        uint256 indexed loanId,
        address indexed borrower,
        uint256 lossAmount,
        uint256 insurancePayout,
        uint256 timestamp
    );
    
    event LoanSecuritized(
        uint256 indexed loanId,
        uint256 nftTokenId,
        address indexed investor,
        uint256 purchasePrice,
        uint256 timestamp
    );
    
    // Modificateurs
    modifier onlyBorrower(uint256 loanId) {
        require(loans[loanId].borrower == msg.sender, "Not borrower");
        _;
    }
    
    modifier onlyApprovedLender() {
        require(accessController.hasRole(msg.sender, "LENDER"), "Not approved lender");
        _;
    }
    
    modifier onlyRiskManager() {
        require(accessController.hasRole(msg.sender, "RISK_MANAGER"), "Not risk manager");
        _;
    }
    
    // Initialisation
    constructor(
        address _riskEngine,
        address _loanNFT,
        address _insuranceModule,
        address _bondingCurve,
        address _dynamicTranche,
        address _accessController
    ) {
        riskEngine = RiskEngine(_riskEngine);
        loanNFT = LoanNFT(_loanNFT);
        insuranceModule = InsuranceModule(_insuranceModule);
        bondingCurve = BondingCurve(_bondingCurve);
        dynamicTranche = DynamicTranche(_dynamicTranche);
        accessController = AccessController(_accessController);
    }
    
    // Fonction principale pour créer un prêt
    function createLoan(
        uint256 amount,
        uint256 duration,
        address collateralToken,
        uint256 collateralAmount,
        bytes memory borrowerData
    ) external nonReentrant returns (uint256) {
        require(amount > 0, "Amount must be > 0");
        require(duration >= 30 days && duration <= 365 days, "Invalid duration");
        
        // Vérification KYC
        require(accessController.isKYCCertified(msg.sender), "KYC required");
        
        // Calcul du score de risque
        uint256 riskScore = riskEngine.calculateRiskScore(
            msg.sender,
            amount,
            duration,
            collateralToken,
            collateralAmount,
            borrowerData
        );
        
        // Détermination de la tranche et du taux d'intérêt via bonding curve
        (uint256 trancheId, uint256 interestRate) = bondingCurve.calculateTerms(
            amount,
            riskScore,
            totalActiveLoans,
            totalValueLocked
        );
        
        // Ajustement dynamique des tranches si nécessaire
        trancheId = dynamicTranche.adjustTrancheAllocation(trancheId, amount, riskScore);
        
        // Création du prêt
        uint256 loanId = ++totalLoans;
        
        loans[loanId] = Loan({
            id: loanId,
            borrower: msg.sender,
            amount: amount,
            interestRate: interestRate,
            duration: duration,
            startTime: block.timestamp,
            riskScore: riskScore,
            trancheId: trancheId,
            status: LoanStatus.PENDING,
            insurance: InsuranceCoverage({
                isInsured: false,
                coveragePercentage: 0,
                premiumPaid: 0,
                insurer: address(0)
            }),
            isSecuritized: false
        });
        
        borrowerLoans[msg.sender].push(loanId);
        
        // Mise à jour des métriques
        totalActiveLoans++;
        totalValueLocked += amount;
        tranchePerformance[trancheId] += amount;
        
        // Émission NFT optionnelle
        uint256 nftTokenId = loanNFT.mint(msg.sender, loanId, amount, interestRate, duration);
        
        // Proposition d'assurance
        _offerInsurance(loanId, riskScore, amount);
        
        emit LoanCreated(
            loanId,
            msg.sender,
            amount,
            interestRate,
            riskScore,
            trancheId,
            block.timestamp
        );
        
        return loanId;
    }
    
    // Fonction de remboursement améliorée
    function repayLoan(uint256 loanId, uint256 amount) external nonReentrant onlyBorrower(loanId) {
        Loan storage loan = loans[loanId];
        
        require(loan.status == LoanStatus.ACTIVE, "Loan not active");
        require(block.timestamp <= loan.startTime + loan.duration, "Loan expired");
        
        uint256 totalDue = loan.amount + 
            (loan.amount * loan.interestRate * (block.timestamp - loan.startTime)) / 
            (365 days * 10000);
        
        require(amount >= totalDue, "Insufficient repayment");
        
        // Mise à jour du statut
        loan.status = LoanStatus.REPAID;
        totalActiveLoans--;
        totalValueLocked -= loan.amount;
        
        // Distribution des fonds
        uint256 profit = amount - loan.amount;
        _distributeRepayment(loanId, loan.amount, profit);
        
        // Mise à jour de la réputation
        riskEngine.updateReputation(msg.sender, true, loan.amount);
        
        // Si NFT existe, le marquer comme remboursé
        loanNFT.markAsRepaid(loanId);
        
        emit LoanRepaid(loanId, msg.sender, amount, profit, block.timestamp);
    }
    
    // Gestion des défauts avec assurance
    function processDefault(uint256 loanId) external onlyRiskManager {
        Loan storage loan = loans[loanId];
        
        require(loan.status == LoanStatus.ACTIVE, "Loan not active");
        require(block.timestamp > loan.startTime + loan.duration, "Loan not expired");
        
        loan.status = LoanStatus.DEFAULTED;
        totalActiveLoans--;
        totalValueLocked -= loan.amount;
        
        uint256 lossAmount = loan.amount;
        uint256 insurancePayout = 0;
        
        // Récupération via assurance si activée
        if (loan.insurance.isInsured) {
            insurancePayout = insuranceModule.processClaim(
                loanId,
                loan.amount,
                loan.insurance.coveragePercentage
            );
            lossAmount -= insurancePayout;
            
            loan.status = LoanStatus.INSURED_PAIDOUT;
        }
        
        // Répartition des pertes selon la tranche
        dynamicTranche.distributeLoss(loan.trancheId, lossAmount);
        
        // Mise à jour de la réputation
        riskEngine.updateReputation(loan.borrower, false, loan.amount);
        
        emit LoanDefaulted(
            loanId,
            loan.borrower,
            lossAmount,
            insurancePayout,
            block.timestamp
        );
    }
    
    // Titrisation du prêt
    function securitizeLoan(uint256 loanId, uint256 salePrice) external nonReentrant {
        Loan storage loan = loans[loanId];
        
        require(loan.borrower == msg.sender, "Not borrower");
        require(loan.status == LoanStatus.ACTIVE, "Loan not active");
        require(!loan.isSecuritized, "Already securitized");
        
        // Vérification du prix de vente
        uint256 currentValue = _calculateCurrentValue(loanId);
        require(salePrice <= currentValue * 110 / 100, "Price too high");
        require(salePrice >= currentValue * 90 / 100, "Price too low");
        
        // Transfert de la propriété via NFT
        uint256 nftTokenId = loanNFT.getTokenId(loanId);
        loanNFT.transferFrom(msg.sender, address(this), nftTokenId);
        
        // Mise à jour du statut
        loan.isSecuritized = true;
        
        // Liste sur le marché secondaire
        SecondaryMarketV2 secondaryMarket = SecondaryMarketV2(
            address(dynamicTranche.getSecondaryMarket())
        );
        
        secondaryMarket.listLoanNFT(
            nftTokenId,
            salePrice,
            loan.interestRate,
            loan.riskScore
        );
        
        emit LoanSecuritized(
            loanId,
            nftTokenId,
            msg.sender,
            salePrice,
            block.timestamp
        );
    }
    
    // Fonctions internes
    function _offerInsurance(uint256 loanId, uint256 riskScore, uint256 amount) private {
        (bool eligible, uint256 premium, uint256 coverage) = insuranceModule.checkEligibility(
            loanId,
            riskScore,
            amount
        );
        
        if (eligible) {
            loans[loanId].insurance = InsuranceCoverage({
                isInsured: true,
                coveragePercentage: coverage,
                premiumPaid: premium,
                insurer: address(insuranceModule)
            });
        }
    }
    
    function _distributeRepayment(uint256 loanId, uint256 principal, uint256 profit) private {
        // Distribution selon la tranche
        dynamicTranche.distributeProfit(loans[loanId].trancheId, principal, profit);
        
        // Frais de plateforme
        uint256 platformFee = profit * 5 / 100; // 5% des intérêts
        feeDistributor.distributeFees(platformFee);
        
        // Récompense de réputation
        reputationToken.mint(loans[loanId].borrower, principal / 1000); // 0.1% en réputation
    }
    
    function _calculateCurrentValue(uint256 loanId) private view returns (uint256) {
        Loan memory loan = loans[loanId];
        uint256 elapsed = block.timestamp - loan.startTime;
        uint256 interestAccrued = (loan.amount * loan.interestRate * elapsed) / 
            (365 days * 10000);
        return loan.amount + interestAccrued;
    }
    
    // Getters et fonctions utilitaires
    function getBorrowerLoans(address borrower) external view returns (uint256[] memory) {
        return borrowerLoans[borrower];
    }
    
    function getLoanDetails(uint256 loanId) external view returns (
        address borrower,
        uint256 amount,
        uint256 interestRate,
        uint256 riskScore,
        uint256 trancheId,
        LoanStatus status,
        bool isInsured,
        bool isSecuritized
    ) {
        Loan memory loan = loans[loanId];
        return (
            loan.borrower,
            loan.amount,
            loan.interestRate,
            loan.riskScore,
            loan.trancheId,
            loan.status,
            loan.insurance.isInsured,
            loan.isSecuritized
        );
    }
    
    // Fonctions administratives
    function updateRiskEngine(address newRiskEngine) external {
        require(accessController.hasRole(msg.sender, "ADMIN"), "Not admin");
        riskEngine = RiskEngine(newRiskEngine);
    }
    
    function emergencyPause() external {
        require(accessController.hasRole(msg.sender, "EMERGENCY_EXECUTOR"), "Not authorized");
        // Mettre en pause toutes les opérations
    }
}