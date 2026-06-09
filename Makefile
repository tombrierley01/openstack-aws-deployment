# Canonical OpenStack (Sunbeam) on-prem deployment — convenience targets.
# Run `make` or `make help` to list available commands.

ANSIBLE       ?= ansible-playbook
ANSIBLE_AD_HOC ?= ansible
PLAYBOOKS     := playbooks
AWS_TF_DIR    ?= infra/aws
AWS_ROLE_TF_DIR ?= infra/aws-github-actions
AWS_BACKEND_CONFIG ?= backend.hcl
AWS_INVENTORY ?= inventory/aws-hosts.yml
AWS_VARS      ?= inventory/aws-vars.yml
AWS_ANSIBLE_ARGS = -i $(AWS_INVENTORY) -e @$(AWS_VARS)

.DEFAULT_GOAL := help
.PHONY: help deps ping preflight deploy prepare bootstrap join-control configure join verify openrc dashboard smoke destroy \
	aws-init aws-plan aws-apply aws-destroy aws-output aws-ping aws-preflight aws-prepare \
	aws-bootstrap aws-join-control aws-configure aws-join aws-deploy aws-verify aws-openrc aws-dashboard aws-smoke \
	aws-role-init aws-role-plan aws-role-apply aws-role-output aws-role-destroy

help: ## Show this help
	@grep -E '^[a-zA-Z_-]+:.*?## .*$$' $(MAKEFILE_LIST) | \
		awk 'BEGIN{FS=":.*?## "}{printf "  \033[36m%-12s\033[0m %s\n", $$1, $$2}'

deps: ## Install required Ansible collections (run once)
	ansible-galaxy collection install -r requirements.yml -p ./.ansible/collections

ping: ## Verify SSH connectivity to all nodes
	$(ANSIBLE_AD_HOC) all -m ping

preflight: ## Run hardware/OS preflight checks only
	$(ANSIBLE) $(PLAYBOOKS)/00-preflight.yml

prepare: ## Install the snap + prepare every node
	$(ANSIBLE) $(PLAYBOOKS)/10-prepare-nodes.yml

bootstrap: ## Bootstrap the control plane on the primary node
	$(ANSIBLE) $(PLAYBOOKS)/20-bootstrap-primary.yml

join-control: ## Join the extra control nodes for HA + resize (no-op if 1 control)
	$(ANSIBLE) $(PLAYBOOKS)/25-join-control.yml

configure: ## Configure networking + demo project, fetch admin-openrc
	$(ANSIBLE) $(PLAYBOOKS)/30-configure-cloud.yml

join: ## Join the 3 worker (compute,storage) nodes
	$(ANSIBLE) $(PLAYBOOKS)/40-join-workers.yml

deploy: ## Full end-to-end deployment (stages 00 -> 50)
	$(ANSIBLE) $(PLAYBOOKS)/site.yml

verify: ## Cluster health checks + boot a smoke-test instance
	$(ANSIBLE) $(PLAYBOOKS)/50-verify.yml

openrc: ## Copy admin-openrc from the control node to ./admin-openrc
	./scripts/fetch-openrc.sh

dashboard: ## Print the Horizon dashboard URL
	$(ANSIBLE_AD_HOC) control_primary -m command -a "sunbeam dashboard-url" -o

smoke: ## Run the standalone smoke test (requires ./admin-openrc)
	./scripts/smoke-test.sh

destroy: ## DANGER: tear down the cluster (requires CONFIRM=DESTROY)
	$(ANSIBLE) $(PLAYBOOKS)/99-destroy.yml -e "confirm=$(CONFIRM)"

aws-init: ## Initialize Terraform for the AWS EC2 Sunbeam stack
	@if [ -f "$(AWS_TF_DIR)/$(AWS_BACKEND_CONFIG)" ]; then \
		terraform -chdir=$(AWS_TF_DIR) init -backend-config=$(AWS_BACKEND_CONFIG); \
	else \
		terraform -chdir=$(AWS_TF_DIR) init -backend=false; \
	fi

aws-plan: ## Plan AWS EC2/VPC/OpenStack-ready infrastructure
	terraform -chdir=$(AWS_TF_DIR) plan

aws-apply: ## Apply AWS infrastructure and generate AWS Ansible inventory/vars
	terraform -chdir=$(AWS_TF_DIR) apply

aws-destroy: ## DANGER: destroy the AWS infrastructure
	terraform -chdir=$(AWS_TF_DIR) destroy

aws-output: ## Show AWS Terraform outputs
	terraform -chdir=$(AWS_TF_DIR) output

aws-ping: ## Verify SSH connectivity to AWS nodes
	$(ANSIBLE_AD_HOC) $(AWS_ANSIBLE_ARGS) all -m ping

aws-preflight: ## Run preflight checks against AWS nodes
	$(ANSIBLE) $(AWS_ANSIBLE_ARGS) $(PLAYBOOKS)/00-preflight.yml

aws-prepare: ## Install the snap + prepare AWS nodes
	$(ANSIBLE) $(AWS_ANSIBLE_ARGS) $(PLAYBOOKS)/10-prepare-nodes.yml

aws-bootstrap: ## Bootstrap the AWS control plane
	$(ANSIBLE) $(AWS_ANSIBLE_ARGS) $(PLAYBOOKS)/20-bootstrap-primary.yml

aws-join-control: ## Join the extra AWS control nodes for HA + resize
	$(ANSIBLE) $(AWS_ANSIBLE_ARGS) $(PLAYBOOKS)/25-join-control.yml

aws-configure: ## Configure AWS Sunbeam networking + demo project
	$(ANSIBLE) $(AWS_ANSIBLE_ARGS) $(PLAYBOOKS)/30-configure-cloud.yml

aws-join: ## Join AWS compute/storage workers
	$(ANSIBLE) $(AWS_ANSIBLE_ARGS) $(PLAYBOOKS)/40-join-workers.yml

aws-deploy: ## Full AWS OpenStack deployment using generated inventory/vars
	$(ANSIBLE) $(AWS_ANSIBLE_ARGS) $(PLAYBOOKS)/site.yml

aws-verify: ## Verify the AWS OpenStack deployment
	$(ANSIBLE) $(AWS_ANSIBLE_ARGS) $(PLAYBOOKS)/50-verify.yml

aws-openrc: ## Copy AWS admin-openrc to ./admin-openrc.aws
	$(ANSIBLE_AD_HOC) $(AWS_ANSIBLE_ARGS) control_primary -m ansible.builtin.fetch -a "src={{ openrc_remote_path }} dest=./admin-openrc.aws flat=true"

aws-dashboard: ## Print the AWS Horizon dashboard URL from the control node
	$(ANSIBLE_AD_HOC) $(AWS_ANSIBLE_ARGS) control_primary -m command -a "sunbeam dashboard-url" -o

aws-smoke: ## Run local smoke test with ./admin-openrc.aws
	OPENRC=./admin-openrc.aws ./scripts/smoke-test.sh

aws-role-init: ## Initialize one-time GitHub Actions AWS role/bootstrap Terraform
	terraform -chdir=$(AWS_ROLE_TF_DIR) init

aws-role-plan: ## Plan one-time GitHub Actions AWS role/bootstrap Terraform
	terraform -chdir=$(AWS_ROLE_TF_DIR) plan

aws-role-apply: ## Apply one-time GitHub Actions AWS role/bootstrap Terraform
	terraform -chdir=$(AWS_ROLE_TF_DIR) apply

aws-role-output: ## Show GitHub Actions AWS role/bootstrap outputs
	terraform -chdir=$(AWS_ROLE_TF_DIR) output

aws-role-destroy: ## DANGER: destroy GitHub Actions AWS role/bootstrap resources
	terraform -chdir=$(AWS_ROLE_TF_DIR) destroy
