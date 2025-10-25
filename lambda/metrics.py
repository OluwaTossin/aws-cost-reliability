import os
from datetime import datetime, timedelta, timezone
import boto3

UTC = timezone.utc
CW_NAMESPACE = os.getenv("CW_NAMESPACE", "Personal/FinOps")
ALB_TG_ARN   = os.getenv("ALB_TARGET_GROUP_ARN", "")
SLO_TARGET   = float(os.getenv("SLO_AVAIL_TARGET", "0.999"))
LAT_OBJ_MS   = float(os.getenv("LATENCY_OBJECTIVE_MS", "800"))
WIN_DAYS     = int(os.getenv("SLO_WINDOW_DAYS", "28"))

cw = boto3.client("cloudwatch")
elbv2 = boto3.client("elbv2")

def _tg_dims():
    """Get dimensions for the ALB target group."""
    if not ALB_TG_ARN:
        return None
    
    tg = elbv2.describe_target_groups(TargetGroupArns=[ALB_TG_ARN])["TargetGroups"][0]
    lb_arn = tg["LoadBalancerArns"][0]
    lb_name = lb_arn.split("loadbalancer/")[-1]
    tg_name = tg["TargetGroupName"]
    
    return [
        {
            "Name": "TargetGroup",
            "Value": f"targetgroup/{tg_name}/{ALB_TG_ARN.split('/')[-1]}"
        },
        {
            "Name": "LoadBalancer",
            "Value": lb_name if lb_name.startswith("app/") else f"app/{lb_name}"
        }
    ]

def latest_p95_ms(dims):
    """Get the latest p95 latency in milliseconds."""
    resp = cw.get_metric_statistics(
        Namespace="AWS/ApplicationELB",
        MetricName="TargetResponseTime",
        Dimensions=dims,
        StartTime=datetime.now(tz=UTC) - timedelta(minutes=15),
        EndTime=datetime.now(tz=UTC),
        Period=60,
        ExtendedStatistics=["p95"]
    )
    
    if not resp.get("Datapoints"):
        return 0.0
    
    latest = sorted(resp["Datapoints"], key=lambda d: d["Timestamp"])[-1]
    sec = list(latest.get("ExtendedStatistics", {}).values())[0]
    return round(float(sec) * 1000.0, 2)

def stat_sum(metric, dims, minutes=15):
    """Get the sum of a metric over the last N minutes."""
    r = cw.get_metric_statistics(
        Namespace="AWS/ApplicationELB",
        MetricName=metric,
        Dimensions=dims,
        StartTime=datetime.now(tz=UTC) - timedelta(minutes=minutes),
        EndTime=datetime.now(tz=UTC),
        Period=60,
        Statistics=["Sum"]
    )
    
    if not r.get("Datapoints"):
        return 0.0
    
    return float(sorted(r["Datapoints"], key=lambda d: d["Timestamp"])[-1]["Sum"])

def compute_burn(avail_target, err_rate):
    """Calculate SLO burn rate."""
    budget = max(1.0 - avail_target, 1e-9)
    return err_rate / budget

def lambda_handler(event, context):
    """Poll ALB metrics and publish to CloudWatch."""
    dims = _tg_dims()
    
    if not dims:
        return {"status": "skipped", "reason": "no_target_group"}

    p95_ms = latest_p95_ms(dims)
    req = stat_sum("RequestCount", dims)
    e5x = stat_sum("HTTPCode_Target_5XX_Count", dims)
    err_rate = (e5x / req) if req > 0 else 0.0
    burn = compute_burn(SLO_TARGET, err_rate)

    cw.put_metric_data(
        Namespace=CW_NAMESPACE,
        MetricData=[
            {"MetricName": "LatencyP95Ms", "Value": p95_ms, "Unit": "Milliseconds"},
            {"MetricName": "Http5xxRate", "Value": err_rate, "Unit": "None"},
            {"MetricName": "SLOBurnRate", "Value": burn, "Unit": "None"}
        ]
    )
    
    return {
        "status": "ok",
        "p95_ms": p95_ms,
        "http5xx_rate": err_rate,
        "slo_burn": burn
    }
