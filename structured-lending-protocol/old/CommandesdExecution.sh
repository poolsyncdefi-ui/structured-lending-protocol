# 1. Compiler tous les contrats (dans PowerShell)
npx hardhat compile

# 2. Déployer sur le réseau Hardhat local
npx hardhat run scripts/deploy-testnet.js

# 3. Créer un pool de test
npx hardhat run scripts/create-test-pool.js

# 4. Exécuter tous les tests
npx hardhat test

# 5. Lancer un nœud local interactif
npx hardhat node