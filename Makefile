-include .env

update :; forge update
install :; forge install && npm install

build :; forge build --sizes
test :; forge test -vvv --ffi
test-unit :; forge test --no-match-contract 'Fork' -vvv
test-fork :; forge test --match-contract 'Fork' -vvv --ffi
gas-snapshot :; forge snapshot --match-contract 'FeeSharesMinter'

check-abis :; npm run check-abis

# Offchain: the root package covers the shared helpers and every robot, so a new robot needs no
# Makefile or CI change. `make test-offchain-<robot>` runs one robot (`shared` for the helpers).
typecheck :; npm run typecheck
test-offchain :; npm test
test-offchain-% :; bun test ./workflows/$*

# ------------------------------------------------------------------------------------------
# CRE workflows: simulate, deploy, activate, pause, delete
#
# Every command needs two things:
#   job     the robot's folder under workflows/         e.g. fee-shares-minter
#   target  a target of its offchain/workflow.yaml      e.g. devnet-settings
#
# Examples:
#   make cre-simulate job=fee-shares-minter target=devnet-settings
#   make cre-deploy   job=fee-shares-minter target=production-settings
#   make cre-deploy   job=fee-shares-minter target=production-settings unsigned=1
#   make cre-activate job=fee-shares-minter target=production-settings
#   make cre-pause    job=fee-shares-minter target=production-settings
#   make cre-delete   job=fee-shares-minter target=production-settings
#
# `unsigned=1` on cre-deploy, and cre-activate / cre-pause / cre-delete always, only print the
# transaction for the owner Safe to send. They send nothing themselves.
#
# cre-simulate runs the workflow's first trigger. Add trigger=1 for the second, and so on.
# ------------------------------------------------------------------------------------------

# The part every command shares: which workflow, where project.yaml and .env are, which target.
# The commands run inside workflows/, so the paths are relative to it.
CRE_WORKFLOW = ./$(job)/offchain --project-root=. --env=../.env --target=$(target)

# Stops with a usage line when job or target is missing.
cre-check:
	@test -n "$(job)" -a -n "$(target)" || { echo "Usage: make $(MAKECMDGOALS) job=<robot> target=<target>"; exit 1; }

cre-simulate: cre-check
	cd workflows && cre workflow simulate $(CRE_WORKFLOW) --non-interactive --trigger-index=$(or $(trigger),0)

cre-deploy: cre-check
	cd workflows && cre workflow deploy $(CRE_WORKFLOW) $(if $(unsigned),--unsigned)

cre-activate: cre-check
	cd workflows && cre workflow activate $(CRE_WORKFLOW) --unsigned --yes

cre-pause: cre-check
	cd workflows && cre workflow pause $(CRE_WORKFLOW) --unsigned --yes

cre-delete: cre-check
	cd workflows && cre workflow delete $(CRE_WORKFLOW) --unsigned --yes

# `cast wallet import <name>` first, then set ACCOUNT_NAME in .env.
deploy-account :; forge script ${contract} --rpc-url ${chain} --account ${ACCOUNT_NAME} -vvvv --slow $(if ${dry},,--verify ${verifier} --broadcast)

DEPLOY_CHAIN_Mainnet := mainnet
DEPLOY_CHAIN_Devnet := tenderly_devnet
DEPLOY_CHAIN_Avalanche := avalanche
DEPLOY_CHAIN_Polygon := polygon
DEPLOY_CHAIN_Optimism := optimism
DEPLOY_CHAIN_Arbitrum := arbitrum
DEPLOY_CHAIN_Base := base
DEPLOY_CHAIN_BNB := bnb
DEPLOY_CHAIN_Gnosis := gnosis
DEPLOY_CHAIN_Scroll := scroll
DEPLOY_CHAIN_Plasma := plasma
DEPLOY_CHAIN_Monad := monad
DEPLOY_CHAIN_Ink := ink
DEPLOY_CHAIN_Linea := linea
DEPLOY_CHAIN_Sonic := sonic
DEPLOY_CHAIN_Celo := celo
DEPLOY_CHAIN_ZkSync := zksync
DEPLOY_CHAIN_XLayer := xlayer
DEPLOY_CHAIN_Mantle := mantle
DEPLOY_CHAIN_MegaEth := megaeth

# Tenderly virtual testnets verify against <rpc-url>/verify with a custom verifier, and chains
# whose explorer isn't on Etherscan with their own; the rest use the default Etherscan verifier
# (foundry.toml [etherscan] + ETHERSCAN_API_KEY).
DEPLOY_VERIFIER_Devnet := --verifier custom --verifier-url $(RPC_TENDERLY_DEVNET)/verify
DEPLOY_VERIFIER_Ink := --verifier blockscout --verifier-url https://explorer.inkonchain.com/api/
DEPLOY_VERIFIER_XLayer := --verifier oklink --verifier-url https://www.oklink.com/api/v5/explorer/contract/verify-source-code-plugin/xlayer

# make deploy-<robot> env=<Chain> [dry=1]: runs the robot's only scripts/Deploy*.s.sol, whose
# contract is named after the file.
deploy-% :; @script="$(wildcard workflows/$*/scripts/Deploy*.s.sol)"; \
	[ "$$(echo $$script | wc -w)" -eq 1 ] || { echo "ERROR: expected one workflows/$*/scripts/Deploy*.s.sol"; exit 1; }; \
	[ -n "$(DEPLOY_CHAIN_${env})" ] || { echo "ERROR: unknown env '${env}'"; exit 1; }; \
	$(MAKE) deploy-account contract=$$script:$$(basename $$script .s.sol) chain=$(DEPLOY_CHAIN_${env}) verifier="$(DEPLOY_VERIFIER_${env})" dry=${dry}
