// scripts/deploy-testnet.js
const { ethers } = require("hardhat");
const fs = require("fs");
const path = require("path");

// Configuration du testnet
const TESTNET_CONFIG = {
  network: "polygonMumbai", // ou "sepolia", "goerli"
  stablecoin: "0x9999f7Fea5938fD3b1E26A12c3f2fb024e194f97", // USDC Mumbai
  chainlinkOracle: "0xd0D5e3DB44DE05E9F294BB0a3bEEaF030DE24Ada", // ETH/USD Mumbai
  creditOracle: "0x1C2252aeeD50e0c9B64bDfF2735Ee3C932F5C408", // Oracle de crédit test
  marketOracle: "0x0715A7794a1dc8e42615F059dD6e406A6594651A", // Oracle marché test
  regulatoryOracle: "0x4C5F0f90a2D4b518aFba11E22AC9b8F6B031d204", // Oracle réglementaire test
  treasury: "0x70997970C51812dc3A010C7d01b50e0d17dc79C8", // Trésorerie test
  kycVerifier: "0x3C44CdDdB6a900fa2b585dd299e03d12FA4293BC", // Vérificateur KYC test
  riskManager: "0x90F79bf6EB2c4f870365E785982E1f101E93b906", // Gestionnaire risque test
  emergencyCouncil: ["0x15d34AAf54267DB7D7c367839AAf71A00a2C6A65"] // Conseil d'urgence
};

async function main() {
  console.log("🚀 Déploiement sur Testnet (Mumbai)...");
  console.log("=========================================");
  
  const [deployer] = await ethers.getSigners();
  console.log("Compte déployeur:", deployer.address);
  console.log("Balance:", ethers.utils.formatEther(await deployer.getBalance()), "MATIC");
  
  // 1. Déploiement des tokens
  console.log("\n📦 1. Déploiement des tokens...");
  
  // Token de gouvernance
  const GovernanceToken = await ethers.getContractFactory("GovernanceToken");
  const governanceToken = await GovernanceToken.deploy();
  await governanceToken.deployed();
  console.log("   GovernanceToken:", governanceToken.address);
  
  // Token de réputation
  const ReputationToken = await ethers.getContractFactory("ReputationToken");
  const reputationToken = await ReputationToken.deploy();
  await reputationToken.deployed();
  console.log("   ReputationToken:", reputationToken.address);
  
  // 2. Déploiement des contrats de base
  console.log("\n🔧 2. Déploiement des contrats de base...");
  
  // KYCRegistry
  const KYCRegistry = await ethers.getContractFactory("KYCRegistry");
  const kycRegistry = await KYCRegistry.deploy(deployer.address);
  await kycRegistry.deployed();
  console.log("   KYCRegistry:", kycRegistry.address);
  
  // AccessController
  const AccessController = await ethers.getContractFactory("AccessController");
  const accessController = await AccessController.deploy(
    deployer.address,
    deployer.address // DAO temporaire
  );
  await accessController.deployed();
  console.log("   AccessController:", accessController.address);
  
  // BondingCurve
  const BondingCurve = await ethers.getContractFactory("BondingCurve");
  const bondingCurve = await BondingCurve.deploy(TESTNET_CONFIG.chainlinkOracle);
  await bondingCurve.deployed();
  console.log("   BondingCurve:", bondingCurve.address);
  
  // LoanNFT
  const LoanNFT = await ethers.getContractFactory("LoanNFT");
  const loanNFT = await LoanNFT.deploy(
    "CrowdLending Positions",
    "CLP",
    "https://testnet-api.crowdlending.io/metadata/",
    "https://testnet-api.crowdlending.io/images/",
    "https://testnet-api.crowdlending.io/contract.json"
  );
  await loanNFT.deployed();
  console.log("   LoanNFT:", loanNFT.address);
  
  // 3. Déploiement des modules avancés
  console.log("\n⚙️ 3. Déploiement des modules avancés...");
  
  // DynamicTranche
  const DynamicTranche = await ethers.getContractFactory("DynamicTranche");
  const dynamicTranche = await DynamicTranche.deploy(
    ethers.constants.AddressZero, // LoanPool sera mis à jour
    loanNFT.address,
    TESTNET_CONFIG.creditOracle,
    TESTNET_CONFIG.marketOracle
  );
  await dynamicTranche.deployed();
  console.log("   DynamicTranche:", dynamicTranche.address);
  
  // DecentralizedGuaranteeFund
  const DecentralizedGuaranteeFund = await ethers.getContractFactory("DecentralizedGuaranteeFund");
  const dgf = await DecentralizedGuaranteeFund.deploy(TESTNET_CONFIG.stablecoin);
  await dgf.deployed();
  console.log("   DecentralizedGuaranteeFund:", dgf.address);
  
  // RiskEngine
  const RiskEngine = await ethers.getContractFactory("RiskEngine");
  const riskEngine = await RiskEngine.deploy(
    ethers.constants.AddressZero, // LoanPool sera mis à jour
    kycRegistry.address,
    TESTNET_CONFIG.creditOracle,
    TESTNET_CONFIG.marketOracle,
    TESTNET_CONFIG.regulatoryOracle
  );
  await riskEngine.deployed();
  console.log("   RiskEngine:", riskEngine.address);
  
  // 4. Déploiement du contrat principal
  console.log("\n🏛️ 4. Déploiement du contrat principal...");
  
  const LoanPool = await ethers.getContractFactory("LoanPool");
  const loanPool = await LoanPool.deploy(
    TESTNET_CONFIG.stablecoin,
    loanNFT.address,
    riskEngine.address,
    dynamicTranche.address,
    dgf.address
  );
  await loanPool.deployed();
  console.log("   LoanPool:", loanPool.address);
  
  // 5. Mise à jour des références
  console.log("\n🔄 5. Mise à jour des références...");
  
  await dynamicTranche.updateLoanPool(loanPool.address);
  console.log("   ✓ DynamicTranche -> LoanPool mis à jour");
  
  await riskEngine.updateLoanPool(loanPool.address);
  console.log("   ✓ RiskEngine -> LoanPool mis à jour");
  
  // 6. Déploiement des modules complémentaires
  console.log("\n📊 6. Déploiement des modules complémentaires...");
  
  // InsuranceModule
  const InsuranceModule = await ethers.getContractFactory("InsuranceModule");
  const insuranceModule = await InsuranceModule.deploy(
    TESTNET_CONFIG.stablecoin,
    dgf.address,
    loanPool.address
  );
  await insuranceModule.deployed();
  console.log("   InsuranceModule:", insuranceModule.address);
  
  // SecondaryMarket
  const SecondaryMarket = await ethers.getContractFactory("SecondaryMarket");
  const secondaryMarket = await SecondaryMarket.deploy(
    loanNFT.address,
    TESTNET_CONFIG.stablecoin,
    bondingCurve.address,
    TESTNET_CONFIG.treasury
  );
  await secondaryMarket.deployed();
  console.log("   SecondaryMarket:", secondaryMarket.address);
  
  // RegulatoryReporting
  const RegulatoryReporting = await ethers.getContractFactory("RegulatoryReporting");
  const regulatoryReporting = await RegulatoryReporting.deploy(
    loanPool.address,
    dgf.address,
    TESTNET_CONFIG.regulatoryOracle
  );
  await regulatoryReporting.deployed();
  console.log("   RegulatoryReporting:", regulatoryReporting.address);
  
  // 7. Déploiement de la gouvernance
  console.log("\n🗳️ 7. Déploiement de la gouvernance...");
  
  // TimelockController
  const TimelockController = await ethers.getContractFactory("TimelockController");
  const timelock = await TimelockController.deploy(
    2 * 24 * 60 * 60, // 2 jours en secondes
    [deployer.address, ...TESTNET_CONFIG.emergencyCouncil],
    [deployer.address]
  );
  await timelock.deployed();
  console.log("   TimelockController:", timelock.address);
  
  // GovernanceDAO
  const GovernanceDAO = await ethers.getContractFactory("GovernanceDAO");
  const governanceDAO = await GovernanceDAO.deploy(
    governanceToken.address,
    timelock.address,
    reputationToken.address,
    loanPool.address,
    4, // quorum 4%
    1, // voting delay 1 block
    45818, // voting period ~7 jours
    ethers.utils.parseEther("1000") // threshold 1000 tokens
  );
  await governanceDAO.deployed();
  console.log("   GovernanceDAO:", governanceDAO.address);
  
  // 8. Configuration des permissions
  console.log("\n🔐 8. Configuration des permissions...");
  
  // Configuration du AccessController
  await accessController.updateGovernanceDAO(governanceDAO.address);
  await accessController.grantRole(
    await accessController.EMERGENCY_COUNCIL_ROLE(),
    TESTNET_CONFIG.emergencyCouncil[0]
  );
  await accessController.grantRole(
    await accessController.RISK_MANAGER_ROLE(),
    TESTNET_CONFIG.riskManager
  );
  console.log("   ✓ AccessController configuré");
  
  // Configuration du KYCRegistry
  await kycRegistry.grantRole(
    await kycRegistry.VERIFIER_ROLE(),
    TESTNET_CONFIG.kycVerifier
  );
  console.log("   ✓ KYCRegistry configuré");
  
  // Configuration du LoanNFT
  await loanNFT.grantRole(
    await loanNFT.MINTER_ROLE(),
    loanPool.address
  );
  await loanNFT.grantRole(
    await loanNFT.UPDATER_ROLE(),
    dynamicTranche.address
  );
  console.log("   ✓ LoanNFT configuré");
  
  // Configuration du RiskEngine
  await riskEngine.grantRole(
    await riskEngine.RISK_ANALYST_ROLE(),
    TESTNET_CONFIG.riskManager
  );
  console.log("   ✓ RiskEngine configuré");
  
  // Configuration de l'InsuranceModule
  await insuranceModule.grantRole(
    await insuranceModule.INSURER_ROLE(),
    deployer.address // Pour les tests
  );
  console.log("   ✓ InsuranceModule configuré");
  
  // 9. Transfert de la propriété à la Timelock
  console.log("\n🏛️ 9. Transfert de la propriété à la Timelock...");
  
  // Transférer l'ownership des contrats à la Timelock
  const contractsToTransfer = [
    { contract: loanPool, name: "LoanPool" },
    { contract: dynamicTranche, name: "DynamicTranche" },
    { contract: dgf, name: "DGF" },
    { contract: riskEngine, name: "RiskEngine" },
    { contract: bondingCurve, name: "BondingCurve" },
    { contract: insuranceModule, name: "InsuranceModule" }
  ];
  
  for (const item of contractsToTransfer) {
    try {
      await item.contract.transferOwnership(timelock.address);
      console.log(`   ✓ ${item.name} transféré à Timelock`);
    } catch (error) {
      console.log(`   ⚠️  ${item.name}: ${error.message}`);
    }
  }
  
  // 10. Enregistrement des adresses
  console.log("\n📝 10. Enregistrement des adresses...");
  
  const addresses = {
    network: TESTNET_CONFIG.network,
    deployer: deployer.address,
    timestamp: new Date().toISOString(),
    contracts: {
      governanceToken: governanceToken.address,
      reputationToken: reputationToken.address,
      kycRegistry: kycRegistry.address,
      accessController: accessController.address,
      bondingCurve: bondingCurve.address,
      loanNFT: loanNFT.address,
      dynamicTranche: dynamicTranche.address,
      dgf: dgf.address,
      riskEngine: riskEngine.address,
      loanPool: loanPool.address,
      insuranceModule: insuranceModule.address,
      secondaryMarket: secondaryMarket.address,
      regulatoryReporting: regulatoryReporting.address,
      timelock: timelock.address,
      governanceDAO: governanceDAO.address
    },
    configuration: TESTNET_CONFIG
  };
  
  // Sauvegarde dans un fichier
  const addressesDir = path.join(__dirname, "..", "deployments");
  if (!fs.existsSync(addressesDir)) {
    fs.mkdirSync(addressesDir, { recursive: true });
  }
  
  const filename = `deployment-${TESTNET_CONFIG.network}-${Date.now()}.json`;
  fs.writeFileSync(
    path.join(addressesDir, filename),
    JSON.stringify(addresses, null, 2)
  );
  
  console.log(`   ✓ Adresses sauvegardées dans: deployments/${filename}`);
  
  // 11. Affichage du résumé
  console.log("\n✅ DÉPLOIEMENT TERMINÉ AVEC SUCCÈS!");
  console.log("=========================================");
  console.log("\n📋 RÉSUMÉ DES ADRESSES:");
  console.log("=========================================");
  
  for (const [name, address] of Object.entries(addresses.contracts)) {
    console.log(`${name.padEnd(25)}: ${address}`);
  }
  
  console.log("\n🔗 Liens d'exploration:");
  console.log(`Polygon Scan: https://mumbai.polygonscan.com/`);
  console.log(`Contract Addresses: deployments/${filename}`);
  
  console.log("\n🚀 Prochaines étapes:");
  console.log("1. Distribuer des tokens de gouvernance aux testeurs");
  console.log("2. Configurer le frontend avec les adresses ci-dessus");
  console.log("3. Exécuter les tests d'intégration");
  console.log("4. Effectuer des tests de charge");
}

// Gestion des erreurs
main()
  .then(() => process.exit(0))
  .catch((error) => {
    console.error("❌ Erreur lors du déploiement:", error);
    process.exit(1);
  });