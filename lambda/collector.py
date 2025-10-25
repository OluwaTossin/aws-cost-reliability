import os, io, csv, json, math
from datetime import datetime, timedelta, timezone
import boto3
from botocore.config import Config

REGION       = os.getenv("AWS_REGION", "eu-west-1")
DATA_BUCKET  = os.getenv("DATA_BUCKET")
SITE_BUCKET  = os.getenv("SITE_BUCKET")
CW_NAMESPACE = os.getenv("CW_NAMESPACE", "Personal/FinOps")
ENV_CONFIG_JSON = os.getenv("ENV_CONFIG_JSON", "")
SNS_TOPIC_ARN   = os.getenv("SNS_TOPIC_ARN", "")

UTC = timezone.utc
cfg = Config(retries={"max_attempts": 10, "mode": "standard"})

ce   = boto3.client("ce", config=cfg, region_name=REGION)
cw   = boto3.client("cloudwatch", config=cfg, region_name=REGION)
logs = boto3.client("logs", config=cfg, region_name=REGION)
ec2  = boto3.client("ec2", config=cfg, region_name=REGION)
s3   = boto3.client("s3", config=cfg, region_name=REGION)
sns  = boto3.client("sns", config=cfg, region_name=REGION)

def _daterange(days=7):
    end = datetime.now(tz=UTC).date()
    start = end - timedelta(days=days)
    return start.isoformat(), end.isoformat()

def _envs():
    if not ENV_CONFIG_JSON:
        return []
    try:
        o = json.loads(ENV_CONFIG_JSON)
        return o.get("environments", [])
    except Exception:
        return []

def ce_sum_by_usage(usages_like, days=7, tag_key=None, tag_value=None):
    start, end = _daterange(days)
    filt = {"Dimensions": {"Key": "SERVICE", "Values": ["Amazon EC2", "EC2 - Other", "Amazon VPC", "AmazonCloudWatch"]}}
    
    if tag_key and tag_value:
        # Cost Explorer tagging filter
        filt = {
            "And": [
                filt,
                {"Tags": {"Key": tag_key, "Values": [tag_value]}}
            ]
        }
    
    resp = ce.get_cost_and_usage(
        TimePeriod={"Start": start, "End": end},
        Granularity="DAILY",
        Metrics=["UsageQuantity", "UnblendedCost"],
        GroupBy=[{"Type": "DIMENSION", "Key": "USAGE_TYPE"}],
        Filter=filt
    )
    
    total_gb, total_cost = 0.0, 0.0
    for day in resp["ResultsByTime"]:
        for g in day.get("Groups", []):
            ut = g["Keys"][0]
            if any(x.lower() in ut.lower() for x in usages_like):
                qty  = float(g["Metrics"]["UsageQuantity"]["Amount"])
                cost = float(g["Metrics"]["UnblendedCost"]["Amount"])
                if "bytes" in ut.lower():
                    qty = qty / (1024**3)
                total_gb  += qty
                total_cost += cost
    
    return round(total_gb, 3), round(total_cost, 2)

def logs_ingest_and_storage(days=1, top_n=10, prefix=None):
    end = datetime.now(tz=UTC)
    start = end - timedelta(days=days)
    paginator = logs.get_paginator("describe_log_groups")
    total_ingest_gb, rows = 0.0, []
    
    for page in paginator.paginate():
        for lg in page.get("logGroups", []):
            name = lg["logGroupName"]
            if prefix and not name.startswith(prefix):
                continue
            
            stored_bytes = lg.get("storedBytes", 0)
            stats = cw.get_metric_statistics(
                Namespace="AWS/Logs",
                MetricName="IncomingBytes",
                Dimensions=[{"Name": "LogGroupName", "Value": name}],
                StartTime=start,
                EndTime=end,
                Period=86400,
                Statistics=["Sum"]
            )
            
            ingest_bytes = 0
            if stats.get("Datapoints"):
                ingest_bytes = max(dp["Sum"] for dp in stats["Datapoints"])
            
            ingest_gb = ingest_bytes / (1024**3)
            total_ingest_gb += ingest_gb
            rows.append({
                "logGroup": name,
                "ingestGB": round(ingest_gb, 3),
                "storedGB": round(stored_bytes / (1024**3), 3),
                "retentionDays": lg.get("retentionInDays", "Never")
            })
    
    rows.sort(key=lambda x: x["ingestGB"], reverse=True)
    return round(total_ingest_gb, 3), rows[:top_n]

def ebs_waste(tag_key=None, tag_value=None):
    # Filter unattached volumes by tag if provided
    vol_filters = [{"Name": "status", "Values": ["available"]}]
    if tag_key and tag_value:
        vol_filters.append({"Name": f"tag:{tag_key}", "Values": [tag_value]})
    
    vols = ec2.describe_volumes(Filters=vol_filters)["Volumes"]
    unattached_gb = sum(v["Size"] for v in vols)

    # Get snapshots owned by this account
    snaps = ec2.describe_snapshots(OwnerIds=["self"])["Snapshots"]
    
    # Filter by tag if provided
    if tag_key and tag_value:
        snaps = [
            s for s in snaps 
            if any(t["Key"] == tag_key and t.get("Value") == tag_value for t in s.get("Tags", []))
        ]

    # Get all AMIs to identify referenced snapshots
    images = ec2.describe_images(Owners=["self"])["Images"]
    img_snap_ids = {
        bdm["Ebs"]["SnapshotId"]
        for img in images
        for bdm in img.get("BlockDeviceMappings", [])
        if bdm.get("Ebs") and bdm["Ebs"].get("SnapshotId")
    }
    
    # Find orphaned snapshots older than 14 days
    cutoff = datetime.now(tz=UTC) - timedelta(days=14)
    orphan = [s for s in snaps if s["StartTime"] < cutoff and s["SnapshotId"] not in img_snap_ids]
    orphan_gb = sum(s.get("VolumeSize", 0) for s in orphan)
    
    return unattached_gb, orphan_gb, len(vols), len(orphan)

def put_metrics(pairs):
    ts = datetime.now(tz=UTC)
    batch = []
    for k, v in pairs.items():
        batch.append({"MetricName": k, "Timestamp": ts, "Value": float(v), "Unit": "None"})
        if len(batch) == 20:
            cw.put_metric_data(Namespace=CW_NAMESPACE, MetricData=batch)
            batch = []
    if batch:
        cw.put_metric_data(Namespace=CW_NAMESPACE, MetricData=batch)

def write_csv(row):
    today = datetime.now(tz=UTC).date().isoformat()
    key = f"summaries/date={today}/kpis.csv"
    buf = io.StringIO()
    writer = csv.DictWriter(buf, fieldnames=list(row.keys()))
    writer.writeheader()
    writer.writerow(row)
    s3.put_object(Bucket=DATA_BUCKET, Key=key, Body=buf.getvalue().encode("utf-8"))
    return key

def read_actions(env_name=None):
    """
    Read actions log from S3 and calculate 30-day savings.
    Format: [{"date":"2025-10-21","env":"prod","label":"...","savings_gbp":12.7,"note":"..."}]
    """
    key = "actions/actions.json"
    try:
        obj = s3.get_object(Bucket=SITE_BUCKET, Key=key)
        items = json.loads(obj["Body"].read())
    except Exception:
        return 0.0, []
    
    today = datetime.now(tz=UTC).date()
    recent = []
    total = 0.0
    
    for a in items:
        try:
            d = datetime.fromisoformat(a.get("date", "")).date()
        except Exception:
            continue
        
        if (today - d).days <= 30 and (env_name is None or a.get("env") == env_name):
            val = float(a.get("savings_gbp", 0))
            total += val
            recent.append(a)
    
    return round(total, 2), recent

def list_history(days=7):
    """Read last N days of summaries to compute anomaly thresholds."""
    out = []
    for i in range(1, days + 1):
        d = (datetime.now(tz=UTC).date() - timedelta(days=i)).isoformat()
        key = f"summaries/date={d}/kpis.csv"
        try:
            obj = s3.get_object(Bucket=DATA_BUCKET, Key=key)
            body = obj["Body"].read().decode("utf-8").strip().splitlines()
            if len(body) < 2:
                continue
            hdr = body[0].split(",")
            vals = body[1].split(",")
            rec = dict(zip(hdr, vals))
            out.append({
                "date": d,
                "interaz_gb": float(rec.get("interaz_gb", 0)),
                "nat_gb": float(rec.get("nat_gb", 0))
            })
        except Exception:
            continue
    return out

def z_anomaly(series, value):
    """Check if value is >= 2 standard deviations above mean."""
    if len(series) < 3:
        return False, 0.0
    
    mu = sum(series) / len(series)
    var = sum((x - mu) ** 2 for x in series) / len(series)
    sd = math.sqrt(var)
    
    if sd == 0:
        return False, 0.0
    
    z = (value - mu) / sd
    return z >= 2.0, z

def maybe_alert(today_vals):
    """Check for anomalies and publish to SNS."""
    if not SNS_TOPIC_ARN:
        return
    
    hist = list_history(days=7)
    if not hist:
        return
    
    series_inter = [r["interaz_gb"] for r in hist]
    series_nat = [r["nat_gb"] for r in hist]
    
    a1, z1 = z_anomaly(series_inter, today_vals["interaz_gb"])
    a2, z2 = z_anomaly(series_nat, today_vals["nat_gb"])
    
    if a1 or a2:
        msg = {
            "date": today_vals["date"],
            "interaz_gb": today_vals["interaz_gb"],
            "nat_gb": today_vals["nat_gb"],
            "zscore_interaz": round(z1, 2),
            "zscore_nat": round(z2, 2),
            "hint": "Check cross-AZ chatty services and NAT egress through endpoints/VPC design."
        }
        sns.publish(
            TopicArn=SNS_TOPIC_ARN,
            Subject="FinOps anomaly detected",
            Message=json.dumps(msg, indent=2)
        )

def lambda_handler(event, context):
    # ===== Global rollup =====
    interaz_gb, interaz_cost = ce_sum_by_usage([
        "DataTransfer-Regional-Bytes", "InterZone-In", "InterZone-Out", "Regional-Bytes"
    ])
    nat_gb, nat_cost = ce_sum_by_usage([
        "NatGateway-Bytes", "NatGateway-DataProcessing-Bytes", "NATDataProcessing"
    ])
    logs_ingest_gb, top_logs = logs_ingest_and_storage(days=1, top_n=10)
    unatt_gb, orphan_gb, unatt_cnt, orphan_cnt = ebs_waste()

    # Savings from global actions
    savings_gbp, actions_list = read_actions(env_name=None)

    # Push metrics (includes SavingsRealizedGBP)
    put_metrics({
        "InterAZGB": interaz_gb,
        "InterAZCost": interaz_cost,
        "NATProcessingGB": nat_gb,
        "NATProcessingCost": nat_cost,
        "LogsIngestGB": logs_ingest_gb,
        "EBSZombieGB": unatt_gb + orphan_gb,
        "EBSUnattachedGB": unatt_gb,
        "EBSOrphanSnapGB": orphan_gb,
        "SavingsRealizedGBP": savings_gbp
    })

    today = datetime.now(tz=UTC).date().isoformat()
    global_row = {
        "date": today,
        "interaz_gb": interaz_gb,
        "interaz_cost": interaz_cost,
        "nat_gb": nat_gb,
        "nat_cost": nat_cost,
        "logs_ingest_gb": logs_ingest_gb,
        "ebs_unattached_gb": unatt_gb,
        "ebs_orphan_snap_gb": orphan_gb,
        "ebs_unattached_cnt": unatt_cnt,
        "ebs_orphan_cnt": orphan_cnt,
        "savings_gbp_30d": savings_gbp
    }
    csv_key = write_csv(global_row)

    # Public JSON: global
    latest = {
        "date": today,
        "kpis": global_row,
        "top_logs": top_logs
    }
    s3.put_object(
        Bucket=SITE_BUCKET,
        Key="public/latest.json",
        Body=json.dumps(latest, indent=2).encode("utf-8"),
        ContentType="application/json"
    )

    # ===== Per-environment breakdown (optional) =====
    envs = _envs()
    env_index = {"environments": [e["name"] for e in envs]}
    
    if envs:
        for e in envs:
            name = e.get("name")
            ce_key = e.get("ce_tag_key")
            ce_val = e.get("ce_tag_value")
            log_prefix = e.get("log_prefix")
            ebs_key = e.get("ebs_tag_key")
            ebs_val = e.get("ebs_tag_value")

            e_inter_gb, e_inter_cost = ce_sum_by_usage(
                ["DataTransfer-Regional-Bytes", "InterZone-In", "InterZone-Out", "Regional-Bytes"],
                tag_key=ce_key,
                tag_value=ce_val
            )
            e_nat_gb, e_nat_cost = ce_sum_by_usage(
                ["NatGateway-Bytes", "NatGateway-DataProcessing-Bytes", "NATDataProcessing"],
                tag_key=ce_key,
                tag_value=ce_val
            )
            e_logs_gb, e_top_logs = logs_ingest_and_storage(prefix=log_prefix)
            e_un_gb, e_or_gb, e_un_ct, e_or_ct = ebs_waste(tag_key=ebs_key, tag_value=ebs_val)
            e_savings, e_actions = read_actions(env_name=name)

            env_row = {
                "date": today,
                "env": name,
                "interaz_gb": e_inter_gb,
                "interaz_cost": e_inter_cost,
                "nat_gb": e_nat_gb,
                "nat_cost": e_nat_cost,
                "logs_ingest_gb": e_logs_gb,
                "ebs_unattached_gb": e_un_gb,
                "ebs_orphan_snap_gb": e_or_gb,
                "ebs_unattached_cnt": e_un_ct,
                "ebs_orphan_cnt": e_or_ct,
                "savings_gbp_30d": e_savings
            }
            
            s3.put_object(
                Bucket=SITE_BUCKET,
                Key=f"public/latest-{name}.json",
                Body=json.dumps({
                    "date": today,
                    "kpis": env_row,
                    "top_logs": e_top_logs
                }, indent=2).encode("utf-8"),
                ContentType="application/json"
            )

        # environments.json for the site dropdown
        s3.put_object(
            Bucket=SITE_BUCKET,
            Key="public/environments.json",
            Body=json.dumps(env_index, indent=2).encode("utf-8"),
            ContentType="application/json"
        )

    # ===== SNS anomaly check (global) =====
    maybe_alert(global_row)

    return {
        "status": "ok",
        "csv_key": csv_key,
        "public": ["public/latest.json", "public/environments.json"]
    }
