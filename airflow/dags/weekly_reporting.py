import os

import pendulum
from airflow.sdk import DAG
from airflow.providers.google.cloud.operators.cloud_run import (
    CloudRunExecuteJobOperator,
)
from airflow.providers.standard.sensors.external_task import ExternalTaskSensor

from config import GCP_PROJECT, DEFAULT_ARGS

with DAG(
    dag_id="weekly_reporting",
    schedule="0 0 * * 1",  # Mondays at 00:00
    start_date=pendulum.datetime(2026, 11, 23, tz="UTC"),
    end_date=pendulum.datetime(2026, 11, 23, tz="UTC"),
    catchup=True,
    params={"week_start": ""},
    tags=["reports", "bigquery", "llm", "weekly"],
    default_args=DEFAULT_ARGS,
) as dag:
    wait_for_dbt_task = ExternalTaskSensor(
        task_id="wait_for_dbt",
        external_dag_id="run_dbt",
        allowed_states=["success"],
        failed_states=["failed"],
        check_existence=True,
        timeout=6000,
        poke_interval=15,
        mode="reschedule",
    )

    run_weekly_analysis_task = CloudRunExecuteJobOperator(
        task_id="run_weekly_analysis",
        project_id=GCP_PROJECT,
        region=os.environ["DBT_REGION"],
        job_name=os.environ["REPORT_JOB"],
        overrides={
            "container_overrides": [
                {
                    "args": [
                        "--week-start",
                        "{{ params.week_start or (data_interval_end - macros.timedelta(days=7)).strftime('%Y-%m-%d') }}",
                    ]
                }
            ]
        },
    )

    wait_for_dbt_task >> run_weekly_analysis_task
