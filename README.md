# azure-webapp-container-cicd

Pipeline completo de **CI/CD** para uma aplicação em contêiner no **Azure App Service**: o **GitHub Actions** testa a imagem, publica no **GitHub Container Registry** e implanta a infraestrutura descrita em **Bicep**, com login no Azure por **OIDC**, sem nenhuma senha guardada no GitHub.

> *End-to-end CI/CD for a containerized app on Azure App Service: GitHub Actions builds and smoke-tests the image, pushes it to GHCR and deploys Bicep infrastructure using OIDC federated credentials (no stored secrets).*

![ci](https://github.com/danielvasco29/azure-webapp-container-cicd/actions/workflows/ci.yml/badge.svg)
![deploy](https://github.com/danielvasco29/azure-webapp-container-cicd/actions/workflows/deploy.yml/badge.svg)

> **Status:** em validação. O CI (build e lint do Bicep, build da imagem e smoke test do contêiner) roda a cada push; o deploy completo numa assinatura de teste ainda está em andamento.

## Por que existe

Subir uma aplicação no App Service pelo portal é rápido, mas cada publicação vira um passo manual: alguém gera a imagem, alguém troca a tag, alguém confere se subiu. Nada disso fica registrado, e o próximo deploy depende de quem lembra como foi feito o anterior.

Aqui o caminho inteiro do commit até a aplicação no ar é código:

- **Toda mudança é testada** antes de ir para a nuvem: o CI constrói a imagem, sobe o contêiner e confere o `/health`.
- **Cada deploy é rastreável**: a imagem leva o SHA do commit como tag, e o smoke test só passa quando a versão no ar é exatamente a do commit.
- **Nenhum segredo de longa duração**: o GitHub se autentica no Azure por federação de identidade (OIDC), com permissão restrita a um grupo de recursos.

## Arquitetura

```mermaid
flowchart LR
    DEV[git push<br/>main] --> CI[ci.yml<br/>Bicep lint + build<br/>docker build + smoke test]
    DEV --> IMG[deploy.yml<br/>build e push]
    IMG --> GHCR[(GHCR<br/>imagem:sha)]
    IMG --> DEP[deploy.yml<br/>login OIDC<br/>az deployment group]
    DEP -->|Bicep| RG
    subgraph RG[rg-webcicd]
        ASP[Plano App Service<br/>Linux B1] --> APP[Web App<br/>contêiner]
        APP --> AI[Application Insights]
        APP -->|logs| LA[(Log Analytics)]
        AI --> LA
    end
    GHCR -->|pull da imagem| APP
    DEP -->|GET /health| APP
```

| Componente | Arquivo | O que faz |
|---|---|---|
| Aplicação | `app/app.py`, `app/Dockerfile` | API mínima em Flask com `/` e `/health`, servida por Gunicorn, rodando sem root |
| Infraestrutura | `infra/main.bicep` | Plano Linux, Web App for Containers, Application Insights, Log Analytics e logs do contêiner |
| Parâmetros | `infra/main.bicepparam` | Valores para deploy manual |
| Integração contínua | `.github/workflows/ci.yml` | Build e lint do Bicep; build da imagem e smoke test local do contêiner |
| Entrega contínua | `.github/workflows/deploy.yml` | Publica a imagem no GHCR, implanta o Bicep e testa a versão no ar |
| Acesso ao Azure | `scripts/setup-oidc.sh` | Cria o registro de aplicativo, a credencial federada e a permissão no grupo |

**Decisões de projeto:**

- **OIDC em vez de service principal com senha.** A credencial federada só aceita tokens de jobs no ambiente `dev` deste repositório. Não existe segredo para vazar nem para expirar.
- **Menor privilégio.** A identidade do pipeline é Colaboradora apenas no grupo de recursos do projeto, não na assinatura.
- **Imagem marcada com o SHA do commit.** O smoke test compara a versão devolvida pelo `/health` com o commit, então um deploy que "subiu" a imagem antiga falha.
- **Endurecimento do App Service.** HTTPS obrigatório, TLS mínimo 1.2, FTP desligado e autenticação básica de FTP e SCM desabilitada.
- **Deploy condicional.** Sem as variáveis do Azure, o pipeline publica a imagem e pula o deploy com um aviso, em vez de falhar.

## Uso

### 1. Configurar o Azure (uma vez)

Pré-requisitos: Azure CLI (`az login`) com permissão para criar registros de aplicativo no Entra ID e atribuir funções.

```bash
git clone https://github.com/danielvasco29/azure-webapp-container-cicd
cd azure-webapp-container-cicd
./scripts/setup-oidc.sh danielvasco29/azure-webapp-container-cicd
```

O script imprime quatro valores. Cadastre-os como **variáveis** (não segredos) em *Settings > Secrets and variables > Actions > Variables* e crie o ambiente `dev` em *Settings > Environments*:

| Variável | Conteúdo |
|---|---|
| `AZURE_CLIENT_ID` | ID do registro de aplicativo |
| `AZURE_TENANT_ID` | ID do locatário |
| `AZURE_SUBSCRIPTION_ID` | ID da assinatura |
| `AZURE_RESOURCE_GROUP` | Grupo de recursos (padrão `rg-webcicd`) |

### 2. Tornar a imagem pública (uma vez)

O App Service baixa a imagem do GHCR sem credencial. Depois do primeiro deploy, em *Packages > azure-webapp-container-cicd > Package settings*, mude a visibilidade para **Public**.

### 3. Publicar

Qualquer push na `main` que altere `app/`, `infra/` ou o workflow dispara o deploy. Também dá para rodar manualmente em *Actions > deploy > Run workflow*.

### Deploy manual (sem pipeline)

```bash
az deployment group what-if --resource-group rg-webcicd --parameters infra/main.bicepparam
az deployment group create  --resource-group rg-webcicd --parameters infra/main.bicepparam
```

### Rodar localmente

```bash
docker build --build-arg APP_VERSION=local -t webcicd app/
docker run --rm -p 8000:8000 webcicd
curl localhost:8000/health
```

## Validação

| Teste | Como | Esperado |
|---|---|---|
| Bicep válido | Job `bicep` do `ci.yml` | Build e lint sem erros |
| Contêiner sobe | Job `container` do `ci.yml` | `/health` responde com o SHA do commit |
| Deploy aplicado | Job `deploy` do `deploy.yml` | Resumo da execução mostra o Web App, a URL e a imagem |
| Versão correta no ar | Passo *Smoke test no Azure* | `/health` da URL pública devolve o SHA do commit em até 5 minutos |
| Logs coletados | `AppServiceConsoleLogs \| take 20` no Log Analytics | Linhas de acesso do Gunicorn |

## Custos e limpeza

O plano `B1`, o Log Analytics e o Application Insights geram custo enquanto existirem. Ao terminar, apague tudo:

```bash
az group delete --name rg-webcicd --yes
az ad app delete --id <AZURE_CLIENT_ID>
```

O segundo comando remove o registro de aplicativo usado pelo pipeline, que fica no Entra ID e não no grupo.

## Licença

MIT
