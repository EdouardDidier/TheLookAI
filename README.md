# TheLookAI

An end-to-end data platform on Google Cloud for a fictional e-commerce store. It ingests orders,
users and web events every day, models them into weekly business KPIs with dbt, and every Monday
asks Gemini to write a business review of the past week. A guardrail checks that review against the
data. Everything is shown in a Streamlit dashboard and deployed with Terraform.

Final project of the Le Wagon Data Engineering bootcamp (2026).

![Dashboard overview](docs/images/dashboard-overview.png)

![Weekly AI review](docs/images/weekly-review.png)

## What it does

- **Ingestion:** Airflow extracts the [TheLook eCommerce](https://console.cloud.google.com/marketplace/product/bigquery-public-data/thelook-ecommerce)
  public dataset to Parquet in Cloud Storage, enriches it with load metadata, and loads it into a raw
  BigQuery dataset. It does one historical backfill, then daily incremental loads.
- **Transformation:** dbt builds staging views, fact and dimension tables, and weekly marts
  (16 KPIs with week-on-week and year-on-year comparisons, channels and categories), all tested.
- **AI weekly review:** a Python job reads the week's KPIs and computes every change and highlight
  itself, so the model never does arithmetic. It then prompts Gemini on Vertex AI and checks every
  number in the answer against the input before storing the review in BigQuery.
- **Dashboard:** a Streamlit app with KPI cards, trends, the funnel and channels, and the AI review
  for any week.
- **Infrastructure as code:** Terraform provisions Cloud Composer 3, the Cloud Run jobs and service,
  BigQuery datasets, Artifact Registry and least-privilege service accounts.

## Architecture

```mermaid
flowchart LR
    src[(BigQuery public data<br/>thelook_ecommerce)]

    subgraph composer[Cloud Composer / Airflow]
        extract[extract_to_GCS]
        load[historical + daily<br/>GCS_to_bigquery]
        dbtdag[run_dbt]
        weekly[weekly_reporting]
    end

    gcs[(Cloud Storage<br/>Parquet)]
    raw[(BigQuery<br/>raw_thelook)]
    analytics[(BigQuery<br/>analytics)]
    reports[(BigQuery<br/>reports)]

    dbtjob[Cloud Run job<br/>dbt build]
    llmjob[Cloud Run job<br/>weekly review]
    gemini{{Vertex AI<br/>Gemini}}
    app[Cloud Run service<br/>Streamlit]

    src --> extract --> gcs --> load --> raw
    load -.-> dbtdag --> dbtjob
    raw --> dbtjob --> analytics
    dbtdag -.-> weekly --> llmjob
    analytics --> llmjob <--> gemini
    llmjob --> reports
    analytics --> app
    reports --> app
```

The DAGs are chained with sensors. The daily load waits for the extract, `run_dbt` waits for the
load, and every Monday `weekly_reporting` waits for `run_dbt`.

## Tech stack

| Layer | Tools |
|---|---|
| Orchestration | Apache Airflow 3 (Cloud Composer 3 in production, Docker Compose locally) |
| Storage and warehouse | Cloud Storage (Parquet), BigQuery |
| Transformation | dbt Core (BigQuery adapter) |
| AI | Gemini on Vertex AI (`google-genai`) |
| Dashboard | Streamlit, Plotly |
| Infrastructure | Terraform, Cloud Run (jobs and service), Artifact Registry, IAM |
| Tooling | Python 3.12, Poetry, Docker, pytest |

## Repository layout

```
├── airflow/      DAGs (extract, historical and daily load, run_dbt, weekly_reporting), local Airflow image
├── dbt/          staging → core / behaviour → kpi marts, tests, Dockerfile for the Cloud Run job
├── reporting/    weekly review job: fetch KPIs → build prompt → Gemini → guardrail → store
├── app/          Streamlit dashboard
├── contracts/    the KPI contract shared by the marts and the review job
├── terraform/    GCP infrastructure
├── tests/        pytest for the reporting job
└── docker-compose.yml   local stack: Airflow, Postgres, dbt, Streamlit
```

Each folder has its own README with details: [dbt](dbt/README.md), [app](app/README.md),
[contracts](contracts/kpi_weekly.md).

## Data model

| Layer | Models |
|---|---|
| Staging (views) | `stg_events`, `stg_orders`, `stg_order_items`, `stg_products`, `stg_users` |
| Core (tables) | `fct_orders`, `fct_order_items`, `dim_customers` |
| Behaviour (tables) | `fct_sessions`, `fct_funnel_daily` |
| KPI marts (tables) | `mart_kpi_weekly`, `mart_channel_weekly`, `mart_category_weekly` |

`mart_kpi_weekly` has one row per complete ISO week. Each KPI comes with its current, previous-week
and year-ago value. The full definitions are in [contracts/kpi_weekly.md](contracts/kpi_weekly.md).

## The AI weekly review

1. **Fetch:** read the week from the marts and compute the week-on-week and year-on-year changes.
   Flag as highlights the changes of at least 5% for amounts and counts, and of at least 1 point
   for rates.
2. **Prompt:** fill a versioned template (`reporting/prompts/`) that may only discuss highlighted
   items, in a fixed order.
3. **Generate:** call Gemini at a low temperature.
4. **Guardrail:** extract every number from the answer and reject any that is not in the input data,
   allowing for rounding.
5. **Store:** write the review, its input, the model, the prompt version and the guardrail result to
   `reports.llm_business_review`. If the guardrail fails, the review is still stored for debugging,
   but the job exits with an error so the Airflow task fails.

## Deploying to GCP

Prerequisites: a GCP project with billing enabled, the `gcloud` CLI, Terraform 1.9 or later, and
Docker.

```bash
PROJECT_ID=<project_id>
REGION=europe-west1           # Composer, Cloud Run and Artifact Registry
BQ_LOCATION=EU                # BigQuery datasets and the Terraform state bucket

# 0. Bootstrap: credentials, the APIs Terraform needs to enable the others, and the state bucket
gcloud auth login
gcloud auth application-default login      # credentials used by Terraform
gcloud config set project $PROJECT_ID
gcloud services enable cloudresourcemanager.googleapis.com serviceusage.googleapis.com
gcloud storage buckets create gs://$PROJECT_ID-tfstate --location=$BQ_LOCATION --uniform-bucket-level-access
gcloud storage buckets update gs://$PROJECT_ID-tfstate --versioning

cd terraform
# Fill in terraform.tfvars from the variables above, then check the Composer image and Gemini model
sed -e "s|^project_id .*|project_id  = \"$PROJECT_ID\"|" \
    -e "s|^region .*|region      = \"$REGION\"|" \
    -e "s|^bq_location .*|bq_location = \"$BQ_LOCATION\"|" \
    terraform.tfvars.example > terraform.tfvars
sed "s|<project_id>|$PROJECT_ID|" backend.hcl.example > backend.hcl
terraform init -backend-config=backend.hcl

# 1. Create the image registry first, so the images can be pushed
terraform apply -target=google_artifact_registry_repository.images

# 2. Build and push the three images
REGISTRY=$REGION-docker.pkg.dev/$PROJECT_ID/thelook
gcloud auth configure-docker $REGION-docker.pkg.dev
# Cloud Run runs amd64 images: --platform matters on Apple Silicon Macs
docker build --platform linux/amd64 -t $REGISTRY/dbt:latest --target dbt ../dbt && docker push $REGISTRY/dbt:latest
docker build --platform linux/amd64 -t $REGISTRY/reporting:latest ../reporting  && docker push $REGISTRY/reporting:latest
docker build --platform linux/amd64 -t $REGISTRY/streamlit:latest ../app        && docker push $REGISTRY/streamlit:latest

# 3. Create the rest of the infrastructure (Composer takes about 25 minutes)
terraform apply

# 4. Upload the DAGs to the Composer bucket
gcloud storage cp ../airflow/dags/*.py "$(terraform output -raw composer_dags_prefix)/"

# 5. Open the dashboard (public, no authentication)
terraform output -raw streamlit_url
```

The state bucket is created with `gcloud` rather than Terraform because Terraform needs it before it
can store any state. The BigQuery dataset names have defaults in `terraform/variables.tf` and can be
overridden in `terraform.tfvars`; Terraform passes them to every job as environment variables.

### Cleaning up

Composer is billed while it runs, so tear the deployment down when you are done. This deletes all
the data in BigQuery. The enabled APIs are left as they are.

```bash
PROJECT_ID=<project_id>       # same value as for the deployment
cd terraform

# 1. Note the Composer bucket (DAGs and the Parquet extracts): Composer does not delete it
COMPOSER_BUCKET=$(terraform output -raw composer_dags_prefix | sed 's|/dags$||')

# 2. Allow Terraform to delete the BigQuery datasets with their tables
terraform apply -var delete_data_on_destroy=true \
  -target=google_bigquery_dataset.raw \
  -target=google_bigquery_dataset.analytics \
  -target=google_bigquery_dataset.reports

# 3. Delete everything Terraform created: Composer, Cloud Run, datasets, registry and images, IAM
terraform destroy -var delete_data_on_destroy=true

# 4. Delete what Terraform does not manage: the Composer bucket and the state bucket
gcloud storage rm --recursive "$COMPOSER_BUCKET"
gcloud storage rm --recursive gs://$PROJECT_ID-tfstate
```

Step 2 is needed because `terraform destroy` uses the settings saved in the state, so the switch has
to be applied before the destroy. Without it, the destroy stops at the first dataset that has
tables: that protects the data from an accidental destroy.

## Running locally

```bash
cp .env.example .env                                   # fill in your project and the key path
cp airflow/.env.airflow.example airflow/.env.airflow   # Airflow user, DB and secrets
cp airflow/.env.postgres.example airflow/.env.postgres
docker compose up -d --build
```

- Airflow: http://localhost:8080
- Streamlit: http://localhost:8501

Locally, Airflow authenticates with a service account key (`GCP_KEY_PATH`). The `run_dbt` and
`weekly_reporting` DAGs start the Cloud Run jobs, so those jobs must be deployed first.

To run the tests:

```bash
poetry install
poetry run pytest
```

## Known limitations

- **Frozen demo window:** for the demo day, the DAGs run on a fixed date range (`CUTOFF_DATE`,
  `DEMO_END_DATE` in `airflow/dags/config.py`) and reload whole tables every day instead of only the
  new rows. Making these configurable is the next step.
- **Recent weeks change over time:** returns arrive weeks after an order, so the return rate of the
  latest weeks is understated until those returns come in.
- The source dataset is synthetic, so the trends are not real business behaviour.

## Team

Built by a team of four:

- **Edouard Didier:** ingestion, Airflow orchestration, Docker, and the Terraform deployment of the whole platform
- **Gabriel** ([@gabdeoliveira](https://github.com/gabdeoliveira)): dbt staging and core models, Streamlit app
- **Olivier Babiard** ([@oliebab](https://github.com/oliebab)): event exploration, behaviour and KPI marts
- **Clemens Reichelt** ([@creichelt](https://github.com/creichelt)): LLM review job, prompts and guardrail
