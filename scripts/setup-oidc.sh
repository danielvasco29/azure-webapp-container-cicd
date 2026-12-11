#!/usr/bin/env bash
# Prepara o Azure para o deploy pelo GitHub Actions com OIDC (federação de identidade).
# Cria: grupo de recursos, registro de aplicativo, service principal, credencial federada
# restrita ao ambiente "dev" deste repositório e a atribuição de Colaborador SÓ no grupo.
# Nenhum segredo é gerado: o GitHub troca um token de curta duração a cada execução.
#
# Uso:  ./scripts/setup-oidc.sh <owner/repositorio> [grupo-de-recursos] [regiao]
# Ex.:  ./scripts/setup-oidc.sh danielvasco29/azure-webapp-container-cicd
# Requer: az login feito com permissão para criar app registrations e atribuir funções no grupo.

set -euo pipefail

REPO="${1:?Informe owner/repositorio}"
RG="${2:-rg-webcicd}"
LOCATION="${3:-brazilsouth}"
APP_NAME="gh-oidc-${REPO//\//-}"

SUBSCRIPTION_ID=$(az account show --query id -o tsv)
TENANT_ID=$(az account show --query tenantId -o tsv)

echo "Assinatura: $SUBSCRIPTION_ID"
echo "Grupo:      $RG ($LOCATION)"
echo "Repositório: $REPO"

az group create --name "$RG" --location "$LOCATION" --output none

APP_ID=$(az ad app list --display-name "$APP_NAME" --query "[0].appId" -o tsv)
if [[ -z "$APP_ID" ]]; then
  APP_ID=$(az ad app create --display-name "$APP_NAME" --query appId -o tsv)
  echo "Registro de aplicativo criado: $APP_ID"
else
  echo "Registro de aplicativo já existe: $APP_ID"
fi

az ad sp show --id "$APP_ID" --output none 2>/dev/null || az ad sp create --id "$APP_ID" --output none

# A credencial só vale para jobs que rodam no ambiente "dev" deste repositório.
CRED_NAME="github-env-dev"
if ! az ad app federated-credential list --id "$APP_ID" --query "[?name=='$CRED_NAME']" -o tsv | grep -q .; then
  az ad app federated-credential create --id "$APP_ID" --parameters "{
    \"name\": \"$CRED_NAME\",
    \"issuer\": \"https://token.actions.githubusercontent.com\",
    \"subject\": \"repo:${REPO}:environment:dev\",
    \"audiences\": [\"api://AzureADTokenExchange\"]
  }" --output none
  echo "Credencial federada criada (repo:${REPO}:environment:dev)"
fi

# Menor privilégio: Colaborador apenas no grupo de recursos do projeto.
az role assignment create \
  --assignee "$APP_ID" \
  --role Contributor \
  --scope "/subscriptions/${SUBSCRIPTION_ID}/resourceGroups/${RG}" \
  --output none

cat <<EOF

Pronto. Cadastre estas VARIÁVEIS (não são segredos) no repositório:
  Settings > Secrets and variables > Actions > Variables

  AZURE_CLIENT_ID       = $APP_ID
  AZURE_TENANT_ID       = $TENANT_ID
  AZURE_SUBSCRIPTION_ID = $SUBSCRIPTION_ID
  AZURE_RESOURCE_GROUP  = $RG

Ou, com o GitHub CLI:
  gh variable set AZURE_CLIENT_ID       --repo $REPO --body $APP_ID
  gh variable set AZURE_TENANT_ID       --repo $REPO --body $TENANT_ID
  gh variable set AZURE_SUBSCRIPTION_ID --repo $REPO --body $SUBSCRIPTION_ID
  gh variable set AZURE_RESOURCE_GROUP  --repo $REPO --body $RG

Crie também o ambiente "dev" em Settings > Environments.
EOF
