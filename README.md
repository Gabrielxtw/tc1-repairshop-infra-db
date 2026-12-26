# tc1-repairshop-infra-db

Banco de dados gerenciado do **TC1 RepairShop**, o sistema da oficina mecânica do Tech Challenge
(FIAP POSTECH SOAT, Fase 3). Este repositório cria na AWS, com Terraform, um **Amazon RDS for SQL
Server** (Express Edition) na rede do cluster e publica a connection string de cada ambiente para a
API e para a Lambda de autenticação.

O projeto está dividido em 4 repositórios:

| Repositório | Conteúdo |
|---|---|
| [TC-1-auto-repair](https://github.com/Gabrielxtw/TC-1-auto-repair) | API .NET, Dockerfile e manifests Kubernetes |
| [tc1-repairshop-infra-k8s](https://github.com/Gabrielxtw/tc1-repairshop-infra-k8s) | Rede (VPC) e cluster EKS |
| **tc1-repairshop-infra-db** (este) | Banco de dados gerenciado (Amazon RDS for SQL Server) |
| [tc1-repairshop-lambda-auth](https://github.com/Gabrielxtw/tc1-repairshop-lambda-auth) | Function serverless de autenticação por CPF |

## Arquitetura

```mermaid
flowchart LR
    subgraph vpc["VPC do tc1-repairshop-infra-k8s · subnets em 2 AZs"]
        pods["Pods da API<br/>namespaces homolog e prod"] -->|1433| rds[("RDS SQL Server Express<br/>bancos TC1RepairShop_homolog<br/>e TC1RepairShop_prod")]
        lambda["Lambda de autenticação<br/>SG db-clients"] -->|1433| rds
    end
    k8s[("S3 · k8s.tfstate")] -->|"vpc_id, subnets,<br/>SG do cluster"| tf["Terraform<br/>(este repositório)"]
    tf -->|cria| rds
    tf -->|grava| ssm["SSM Parameter Store<br/>uma connection string por ambiente"]
    ssm -.->|lida no deploy| pods
    ssm -.->|lida no deploy| lambda
```

## Por que RDS for SQL Server Express

- **Gerenciado:** a AWS instala, atualiza, faz backup e monitora o banco. Na fase anterior o SQL
  Server rodava num container em uma EC2, e tudo isso ficava com a equipe.
- **Mesmo engine da API:** a aplicação já usa SQL Server (EF Core e migrations), então a troca não
  exige nenhuma mudança de código.
- **Express Edition:** a licença já vem incluída no preço da instância e atende ao volume do projeto
  (limite de 10 GB por banco).

## Tecnologias

- Terraform 1.16, com state no S3 e lock nativo, e providers AWS 6.x e random
- Amazon RDS for SQL Server 2022 Express Edition
- AWS Systems Manager Parameter Store (SecureString)
- GitHub Actions
- AWS Academy Learner Lab (us-east-1)

## O que é criado

| Arquivo | Recursos | Por quê |
|---|---|---|
| `database.tf` | Instância RDS (db.t3.small, 20 GiB gp3, privada), subnet group, senha aleatória, security group do banco e security group `db-clients` | O banco só aceita conexões na porta 1433 vindas do cluster (security group do EKS) e de quem usa o grupo `db-clients` (a Lambda). |
| `ssm.tf` | Um parâmetro SecureString por ambiente | A API e a Lambda leem a connection string no deploy, sem depender deste state. |
| `outputs.tf` | — | Dados para os outros repositórios (abaixo). |

O RDS for SQL Server não recebe nome de banco na criação: a própria API cria `TC1RepairShop_homolog`
e `TC1RepairShop_prod` ao subir, quando roda as migrations do EF Core. A versão (SQL Server 2022, a
mais recente disponível) e a classe da instância são conferidas com a AWS já no `terraform plan`.

## Contrato com os outros repositórios

**Lê** do state do [tc1-repairshop-infra-k8s](https://github.com/Gabrielxtw/tc1-repairshop-infra-k8s)
(`terraform_remote_state`, key `tc1-repairshop/k8s.tfstate`): `vpc_id`, `public_subnet_ids` e
`cluster_security_group_id`.

**Publica:**

| Onde | O quê | Quem usa |
|---|---|---|
| SSM `/tc1-repairshop/homolog/db/connection-string` | Connection string do ambiente de homologação | Pipeline da API (namespace `homolog`) |
| SSM `/tc1-repairshop/prod/db/connection-string` | Connection string de produção | Pipeline da API (namespace `prod`) e Lambda |
| Output `db_client_security_group_id` | Security group que dá acesso ao banco | Lambda de autenticação |
| Outputs `db_endpoint`, `db_port`, `db_engine_version` | Dados da instância | Consulta e documentação |

Formato da connection string (chave `ConnectionStrings__DefaultConnection` da API):

```
Server=<endpoint>,1433;Database=TC1RepairShop_<ambiente>;User Id=tcadmin;Password=<gerada>;TrustServerCertificate=True
```

Para ler um parâmetro:

```bash
aws ssm get-parameter --with-decryption --name /tc1-repairshop/prod/db/connection-string --query Parameter.Value --output text
```

## Ordem entre os repositórios

- **Subir:** infra-k8s → infra-db → lambda-auth → aplicação.
- **Destruir:** aplicação → lambda-auth → infra-db → infra-k8s. O infra-db lê o state do infra-k8s
  até no `destroy`, então destrua o banco antes do cluster.

## Como usar

Pré-requisitos: Terraform 1.11+ e AWS CLI v2, com o
[tc1-repairshop-infra-k8s](https://github.com/Gabrielxtw/tc1-repairshop-infra-k8s) já aplicado na
mesma conta. Os comandos rodam em bash (Git Bash no Windows), na raiz deste repositório.

1. **Credenciais**: no Learner Lab, *Start Lab* → *AWS Details* → *AWS CLI: Show*, e copie as três
   linhas para `~/.aws/credentials`. Elas expiram a cada sessão (~4 h).
2. **Subir** (o RDS leva de 15 a 25 min). O bucket do state é o mesmo do infra-k8s, que já existe:
   ```bash
   terraform init -backend-config="bucket=tc1-repairshop-tfstate-$(aws sts get-caller-identity --query Account --output text)"
   terraform plan -out=tfplan
   terraform apply tfplan
   ```
3. **Destruir ao terminar**, antes do infra-k8s:
   ```bash
   terraform plan -destroy -out=tfplan
   terraform apply tfplan
   ```

## Pipeline (GitHub Actions)

`.github/workflows/terraform.yml`:

| Evento | O que roda |
|---|---|
| Pull request para `main` ou `homolog` | **Validate**: `fmt`, `init` e `validate`, sem credenciais AWS |
| Pull request para `main` | **Only homolog into main** (`branch-policy.yml`): só aceita PRs vindos da `homolog` |
| Push em `homolog` | Validate e `terraform plan` (precisa do infra-k8s aplicado) |
| Push em `main` (merge de PR da `homolog`) | Validate e `terraform apply` |
| *Run workflow* (manual) | `plan`, `apply` ou `destroy`; `apply` e `destroy` só a partir da `main` |

Secrets do repositório: `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY` e `AWS_SESSION_TOKEN`,
atualizados a cada sessão do lab.

As branches `main` (produção) e `homolog` são protegidas: mudanças entram só por pull request, com o
check **Validate** verde. Homologação e produção usam a mesma instância, com um banco para cada uma;
a `homolog` só mostra o plano, e só a `main` altera a infraestrutura.

## APIs

Este repositório não expõe APIs. O Swagger da API está documentado no
[repositório da aplicação](https://github.com/Gabrielxtw/TC-1-auto-repair).

## Custos

A instância RDS cobra por hora enquanto existir, mesmo com o lab parado, e as instâncias T3 do RDS
for SQL Server rodam no modo *Unlimited* (uso alto de CPU por muito tempo gera cobrança extra de
créditos). Valores atuais na [página de preços do RDS for SQL Server](https://aws.amazon.com/rds/sqlserver/pricing/).
O crédito do lab é de US$ 50, então destrua o ambiente quando não estiver usando.

## Limitações

Escolhas para um ambiente acadêmico com crédito limitado:

- Express Edition: sem Multi-AZ (uma única zona) e limite de 10 GB por banco.
- Uma instância para os dois ambientes, com um banco para cada um.
- A API conecta com o usuário master da instância.
- Backup automático por 1 dia e sem snapshot final ao destruir.
- A senha fica no state, que é criptografado no S3 e fica fora do git, e no SSM como SecureString.
