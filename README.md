# 🚀 vLLM on AWS EC2 GPU Instances

A hands-on AWS lab for serving language models with **vLLM on a GPU EC2 instance**, using **Terraform** for infrastructure, **cloud-init** for installation, and **Amazon CloudWatch** for infrastructure and inference observability.

The repository includes a single-instance SPOT deployment, an encrypted root volume, GPU/RAM monitoring, a CloudWatch dashboard, and Prometheus scraping of vLLM's `/metrics` endpoint.

> **Status:** Implemented infrastructure and bootstrap configuration for an iterative GPU inference lab. Terraform installs vLLM through EC2 user data; **starting a model server remains a separate step**. An optional `systemd` unit is documented below for startup after reboot. Production hardening and monitoring refinements remain work in progress.

**Documentation snapshot:** `master` at [`37e578e`](https://github.com/tomteresz/vllm-on-ec2/commit/37e578e1f4a1afd25df87ba7d3337613d81ce32f), reviewed on 16 October 2026.

## ✨ What's Included

- **Terraform infrastructure:** VPC, public/private subnets, routing, Internet Gateway, regional NAT Gateway, GPU SPOT instance, IAM role, and instance profile.
- **GPU host bootstrap:** Python 3.13, a virtual environment, vLLM installation as `ec2-user`, and CUDA/import checks.
- **Model-serving examples:** `facebook/opt-125m` for a smoke test and `Qwen/Qwen2.5-0.5B-Instruct` for chat inference.
- **CloudWatch GPU and RAM metrics:** Utilization, memory, temperature, and power measurements collected every 60 seconds.
- **Inference metrics scraping:** CloudWatch Agent scrapes six selected Prometheus metric names from the local vLLM server.
- **Dashboard and tag-based discovery:** CloudWatch widgets for EC2 health, CPU, networking, and GPU metrics; native EC2 queries select instances tagged `gpu=yes`.
- **Operational guidance:** SSH tunneling, API checks, optional `systemd` configuration, logs, and teardown.

The latest [Prometheus scraping commit](https://github.com/tomteresz/vllm-on-ec2/commit/37e578e1f4a1afd25df87ba7d3337613d81ce32f) adds the inference scrape configuration and `model.cfg` examples.

## 🏗️ Architecture

The access path below follows this README's localhost-bound server examples and SSH tunnel.

```mermaid
flowchart TD
    client["API client"] -->|"SSH tunnel: TCP 8000"| api["vLLM on GPU EC2"]
    api --> gpu["NVIDIA GPU"]
    api -->|"Prometheus /metrics"| agent["CloudWatch Agent"]
    gpu -->|"GPU telemetry"| agent
    agent -->|"GPU and RAM metrics"| custom["CloudWatch: GPU/vLLM"]
    agent -->|"Prometheus scrape data"| logs["CloudWatch Logs: /aws/ec2/vllm-metrics"]
    custom --> dashboard["CloudWatch dashboard"]
    native["Native EC2 metrics"] --> dashboard
```

### Current Infrastructure Defaults

| Component | Implementation |
| --- | --- |
| Region | `eu-central-1` |
| VPC | `192.168.100.0/24`; default name prefix `main-vpc-dev` |
| Public subnets | Three `/27` subnets: `192.168.100.0/27`, `192.168.100.32/27`, and `192.168.100.64/27` |
| Private subnets | Three `/27` subnets: `192.168.100.96/27`, `192.168.100.128/27`, and `192.168.100.160/27`; explicitly placed in AZs `a`, `b`, and `c` |
| Routing | Public subnets use the Internet Gateway; private subnets use a regional NAT Gateway |
| GPU instance | One `g4dn.xlarge` SPOT instance in the first public subnet, with a public IPv4 address |
| AMI and SSH key | Fixed AMI `ami-01450836fcc589c97` and existing key pair `ff-ec2-key` |
| Storage | 60 GiB encrypted `gp3` root volume; deleted on instance termination |
| Instance IAM | Dedicated role/profile with `CloudWatchAgentServerPolicy` |
| Inbound access | TCP `22` from the public `/32` address detected on the machine running Terraform |
| Outbound access | All IPv4 traffic |
| Monitoring | CloudWatch Agent, a Terraform-managed dashboard, and regional resource-tag telemetry enrichment |

The public-subnet resource names contain AZ suffixes, but those resources do **not** set `availability_zone` explicitly. The private subnets do.

Despite the security group's `all-inbound` name and description, its actual ingress rule permits **SSH only**. TCP `8000` is not opened by Terraform.

### Terraform State

The active backend is **local**, at `terraform/mystate/terraform.tfstate`.

Terraform also creates a versioned, AES256-encrypted S3 bucket and a DynamoDB `LockID` table, with default names `main-vpc-dev-state` and `main-vpc-dev-lock`. These are managed resources; they are **not the active backend**. The S3 backend block is commented out. A remote-state migration is a separate operation.

## 📁 Repository Layout

| Path | Purpose |
| --- | --- |
| [`README.md`](README.md) | Deployment, inference, monitoring, and operations guide |
| [`model.cfg`](model.cfg) | Manual Qwen launch and API-request notes |
| [`terraform/main.tf`](terraform/main.tf) | Networking, IAM, instance profile, GPU EC2 instance, and user-data attachment |
| [`terraform/security-groups.tf`](terraform/security-groups.tf) | SSH ingress from the detected client IP and outbound access |
| [`terraform/terraform.tf`](terraform/terraform.tf) | Version requirements, AWS provider, local backend, S3 bucket, and DynamoDB table |
| [`terraform/variables.tf`](terraform/variables.tf) | Input defaults and derived names/client CIDR |
| [`terraform/userdata.sh`](terraform/userdata.sh) | CloudWatch/Prometheus configuration and vLLM installation |
| [`terraform/cwconfig.sh`](terraform/cwconfig.sh) | CloudWatch Agent reconfiguration helper; expects the referenced Prometheus YAML to exist |
| [`terraform/monitoring.tf`](terraform/monitoring.tf) | Dashboard and resource-tag telemetry enrichment |
| [`terraform/test_gpu_ec2.json`](terraform/test_gpu_ec2.json) | CloudWatch dashboard definition |
| [`terraform/outputs.tf`](terraform/outputs.tf) | Network/backend names and an SSH command |
| [`terraform/readme.md`](terraform/readme.md) | Additional Terraform notes |

`model.cfg` is a command notebook. It is not read by Terraform or user data, and it is not a shell script to source as a whole.

## ✅ Prerequisites and Configuration

- **Terraform 1.15.8 exactly**, matching `terraform/terraform.tf`.
- AWS CLI credentials with permission to provision the resources in this configuration, including IAM and observability resources.
- AWS provider **6.56.0** and HTTP provider **3.6.0**, selected by `terraform init`.
- The configured EC2 key pair and its private key on your workstation.
- GPU SPOT quota and available capacity in the target region.
- An AMI compatible with the instance type, `dnf`, `ec2-user`, and the Python 3.13 packages used by the script.
- A working NVIDIA driver on that AMI. **User data does not install NVIDIA drivers.**
- Outbound access for OS packages, Python packages, Hugging Face downloads, and CloudWatch publishing.

### Review Environment-Specific Values

| Location | Values to review |
| --- | --- |
| `terraform/variables.tf` | Windows-specific AWS config/credential paths, region, VPC name, environment, and VPC CIDR |
| `terraform/main.tf` | AMI, instance type, SSH key, subnet CIDRs/AZs, and fixed IAM role/profile names |
| `terraform/terraform.tf` | Exact versions, state path, and globally unique S3 bucket naming |
| `terraform/monitoring.tf` | Fixed dashboard name and telemetry-enrichment region |
| `terraform/test_gpu_ec2.json` | Widget regions, queries, and `gpu=yes` tag filter |

For a Linux workstation, an ignored `terraform/terraform.tfvars` file can override the credential paths:

```hcl
shared_config_files      = "/home/your-user/.aws/config"
shared_credentials_files = "/home/your-user/.aws/credentials"
```

Changing `aws_region` alone does not update the fixed AMI, private-subnet AZs, or monitoring regions.

## 🚀 Deploy with Terraform

### 1. Provision the Instance

```bash
git clone https://github.com/tomteresz/vllm-on-ec2.git
cd vllm-on-ec2/terraform

terraform version
terraform init
terraform fmt -check
terraform validate
terraform plan
terraform apply
terraform output
```

The `test_gpu_ec2_public_ip` output contains a **complete SSH command**, including a workstation-specific key path. Update that path for your machine; the output value is not just an IP address.

The SSH allowlist follows the public IP detected during Terraform evaluation. If your client network changes, refresh that rule through Terraform.

### 2. Verify Bootstrap on the EC2 Host

Connect as `ec2-user` and inspect cloud-init:

```bash
sudo cloud-init status --wait --long
sudo tail -n 100 /var/log/user-data.log
sudo tail -n 100 /var/log/cloud-init-output.log

nvidia-smi
source /home/ec2-user/vllm/.venv/bin/activate
python -c "import torch; print('CUDA available:', torch.cuda.is_available())"
python -c "import vllm; print('vLLM version:', vllm.__version__)"
```

`terraform apply` finishing does not mean package installation has finished. Wait for cloud-init and inspect its logs before starting inference.

### What User Data Automates

1. Installs Amazon CloudWatch Agent.
2. Writes GPU/RAM metric collection settings and the Prometheus/EMF configuration.
3. Writes `/opt/aws/amazon-cloudwatch-agent/etc/prometheus.yaml`.
4. Starts and enables CloudWatch Agent.
5. Installs Python 3.13 and build dependencies.
6. Creates `/home/ec2-user/vllm/.venv` and installs the unpinned `vllm` package as `ec2-user`.
7. Removes `torchcodec` as the current lab workaround and checks the vLLM CLI, CUDA availability, and installed version.

The script does not launch a model or install a `vllm.service` unit. Initial scrape errors are expected until a server is listening on `127.0.0.1:8000`. The script uses `set -euo pipefail`, so an earlier failed bootstrap step can prevent later installation steps from running.

## 🧠 Start a Model

Run these commands as `ec2-user` on the EC2 host. Use one model server at a time on port `8000`.

| Model | Purpose |
| --- | --- |
| `facebook/opt-125m` | Small completion-model smoke test |
| `Qwen/Qwen2.5-0.5B-Instruct` | Chat example recorded in `model.cfg` |
| `Qwen/Qwen2.5-7B-Instruct` | Optional larger-model experiment; size the weights, KV cache, and runtime overhead for the available VRAM |

### Qwen Chat Server

```bash
source /home/ec2-user/vllm/.venv/bin/activate

vllm serve Qwen/Qwen2.5-0.5B-Instruct \
  --host 127.0.0.1 \
  --port 8000 \
  --dtype float16 \
  --max-model-len 4096 \
  --gpu-memory-utilization 0.85
```

These settings follow the small-Qwen example in `model.cfg`, with a localhost bind for SSH-tunnel access. The notebook uses `0.0.0.0`; changing the bind address does not change the security-group rules.

The model downloads on first use and is cached on the instance's root filesystem. No dedicated persistent model volume is provisioned.

### Optional OPT Smoke Test

Stop the Qwen process before starting this server:

```bash
vllm serve facebook/opt-125m \
  --host 127.0.0.1 \
  --port 8000 \
  --dtype float16 \
  --gpu-memory-utilization 0.20 \
  --max-model-len 512
```

Use `/v1/completions` with a plain `prompt` for OPT. Use `/v1/chat/completions` with `messages` for the Qwen Instruct example.

## 🔌 Access and Test the API

### Open an SSH Tunnel from Your Workstation

Use the instance IP from Terraform's SSH output and your local private-key path:

```bash
ssh -i /path/to/ff-ec2-key.pem \
  -N -L 8000:127.0.0.1:8000 \
  ec2-user@PUBLIC_IP
```

Leave this session open. In another workstation terminal, check the API through the tunnel:

```bash
curl --fail http://127.0.0.1:8000/health
curl --fail http://127.0.0.1:8000/v1/models

curl --fail http://127.0.0.1:8000/v1/chat/completions \
  -H 'Content-Type: application/json' \
  -d '{
    "model": "Qwen/Qwen2.5-0.5B-Instruct",
    "messages": [{"role": "user", "content": "Explain GPU inference in one sentence."}],
    "max_tokens": 100,
    "temperature": 0.2
  }'
```

When running OPT, test its completion endpoint instead:

```bash
curl --fail http://127.0.0.1:8000/v1/completions \
  -H 'Content-Type: application/json' \
  -d '{"model":"facebook/opt-125m","prompt":"AWS EC2 is","max_tokens":30}'
```

The request's `model` must match the model currently served. Keep the prompt plus generated tokens within the server's configured context window.

## ⚙️ Optional: Run vLLM with systemd

Stop any foreground model server first. Create the following unit **on the EC2 host** to run the Qwen example after reboot and restart it after a process failure.

This is a manual setup step; the repository's bootstrap does not create the unit.

```bash
sudo tee /etc/systemd/system/vllm.service >/dev/null <<'EOF'
[Unit]
Description=vLLM inference server
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=ec2-user
WorkingDirectory=/home/ec2-user/vllm
Environment=HF_HOME=/home/ec2-user/.cache/huggingface
ExecStart=/home/ec2-user/vllm/.venv/bin/vllm serve Qwen/Qwen2.5-0.5B-Instruct --host 127.0.0.1 --port 8000 --dtype float16 --max-model-len 4096 --gpu-memory-utilization 0.85
Restart=on-failure
RestartSec=10
LimitNOFILE=65535

[Install]
WantedBy=multi-user.target
EOF

sudo systemctl daemon-reload
sudo systemctl enable --now vllm.service
sudo systemctl status vllm.service --no-pager
```

This unit sends output to the system journal:

```bash
sudo journalctl -u vllm.service -n 100 --no-pager
sudo journalctl -u vllm.service -f
```

After editing the unit, run `sudo systemctl daemon-reload` and `sudo systemctl restart vllm.service`.

## 📊 CloudWatch and Prometheus Monitoring

### GPU and Host Memory

CloudWatch Agent is configured to collect the following every **60 seconds** into **`GPU/vLLM`**, with instance ID/type dimensions configured:

| Source | Measurements |
| --- | --- |
| NVIDIA GPU | GPU utilization, memory utilization, total/used/free GPU memory, temperature, and power draw |
| Host RAM | Used percentage, available memory, used memory, and total memory |

The dashboard searches for GPU metrics such as `nvidia_smi_utilization_gpu`, `nvidia_smi_memory_total`, and `nvidia_smi_memory_free`.

### vLLM Inference Scraping

The CloudWatch Agent performs the Prometheus scrape. The generated YAML configures job `vllm`, target **`127.0.0.1:8000/metrics`**, a **60-second interval**, and a **50-second timeout**.

Its keep-filter contains these exact metric names:

| Metric | Signal |
| --- | --- |
| `vllm:num_requests_running` | Requests currently running |
| `vllm:kv_cache_usage_perc` | KV cache utilization |
| `vllm:prefix_cache_queries` | Prefix-cache queries |
| `vllm:prefix_cache_hits` | Prefix-cache hits |
| `vllm:prompt_tokens_total` | Prompt-token counter |
| `vllm:generation_tokens_total` | Generated-token counter |

The configured log group is **`/aws/ec2/vllm-metrics`**, and the EMF processor's configured metric namespace is **`vLLM/Inference`**.

**Metric extraction still needs verification:** the committed `emf_processor` sets the namespace but does not define `metric_declaration` selectors or dimensions for these custom vLLM metrics. Verify the emitted EMF and add the appropriate declarations before relying on `vLLM/Inference` metrics or alarms. See the [AWS Prometheus-on-EC2 configuration guide](https://docs.aws.amazon.com/AmazonCloudWatch/latest/monitoring/CloudWatch-Agent-PrometheusEC2.html).

Because vLLM is unpinned, compare the running server's `/metrics` output with the filter. Metric names and counter suffixes can differ between releases.

### Dashboard

Terraform creates **`CloudWatch-Dashboard-4-test-gpu-ec2-resource`** with CPU utilization, network traffic, EC2 status checks, and GPU memory/utilization widgets.

Native EC2 queries filter on `tag.gpu = 'yes'`, matching the instance tag. Resource-tag telemetry enrichment is also declared in `monitoring.tf`.

The JSON includes CPU-credit widgets, which apply to burstable EC2 families and will not provide CPU-credit data for the default `g4dn.xlarge`. See [EC2 CloudWatch metrics](https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/viewing_metrics_with_cloudwatch.html). The current dashboard does not include inference widgets for the six scraped vLLM metrics.

### Monitoring Checks

On the EC2 host:

```bash
curl --fail http://127.0.0.1:8000/metrics

sudo /opt/aws/amazon-cloudwatch-agent/bin/amazon-cloudwatch-agent-ctl \
  -m ec2 -a status
sudo systemctl status amazon-cloudwatch-agent --no-pager
sudo tail -n 100 /opt/aws/amazon-cloudwatch-agent/logs/amazon-cloudwatch-agent.log
sudo cat /opt/aws/amazon-cloudwatch-agent/etc/prometheus.yaml
```

From a workstation with AWS CLI access:

```bash
aws cloudwatch list-metrics --namespace GPU/vLLM --region eu-central-1
aws cloudwatch list-metrics --namespace vLLM/Inference --region eu-central-1
aws logs describe-log-groups --log-group-name-prefix /aws/ec2/vllm-metrics --region eu-central-1
```

`cwconfig.sh` rewrites/reloads the agent configuration but does not create `prometheus.yaml`. Preserve or create that file before using the helper on a host that has not completed the user-data setup.

## 🧰 Troubleshooting

| Symptom | Checks |
| --- | --- |
| SSH times out | Verify the instance IP, key, public route, SPOT instance state, and current client-IP allowlist |
| `nvidia-smi` fails | Check that the selected AMI has working NVIDIA drivers; user data does not install them |
| Virtual environment is missing | Inspect `/var/log/user-data.log` and cloud-init output; an earlier agent/package error can stop the script |
| CUDA is unavailable | Check `nvidia-smi` and the PyTorch CUDA check above; verify the AMI, driver, and installed build |
| GPU memory error | Check other GPU processes, model size, and context length; a larger memory fraction cannot make oversized weights fit |
| API connection refused | Confirm the model is running, its bind address/port, and the SSH tunnel; port `8000` is not directly allowed by the security group |
| Prometheus scrape errors | Confirm `/metrics` responds locally and the scrape YAML exists; scraping begins before the model server starts |
| Logs exist but inference metrics are absent | Inspect emitted EMF and `metric_declaration` rules, metric names, dimensions, and IAM/agent errors |
| systemd start fails | Inspect `sudo journalctl -u vllm.service -n 100 --no-pager` and verify the virtual-environment path |

For an API smoke test, wait for model loading to finish, confirm `/health` and `/v1/models`, then submit an inference request. Repeat those checks after model or dependency changes.

## 🧹 Cleanup

Run from the local `terraform/` directory that holds the state used for deployment:

```bash
terraform plan -destroy
terraform destroy
```

The root volume and its model cache are deleted with the instance. Terraform also manages the VPC, NAT Gateway, dashboard, IAM resources, and the S3/DynamoDB resources in this configuration.

Keep the local state until teardown finishes. A nonempty versioned S3 bucket can block deletion; review its contents rather than assuming it contains only disposable lab data. Agent-created CloudWatch log groups are not declared as Terraform resources here, so review their retention and cleanup separately.

Stopping vLLM alone leaves the EC2 instance and networking resources provisioned.

## ⚠️ Current Lab Limitations

- Single SPOT instance with termination on interruption; no Auto Scaling group, automatic replacement, or failover.
- vLLM installation is automated, while model selection/startup and the optional service unit are manual.
- Fixed AMI, instance type, key, IAM names, dashboard name, and several region/AZ values.
- Python packages and model revisions are unpinned; the installed vLLM build can change between deployments.
- State remains local; S3 and DynamoDB resources are present for a future migration.
- Model cache shares the disposable root volume.
- Prometheus scrape rules are present, but custom EMF extraction and inference dashboards need completion/validation.
- No CloudWatch alarms, HTTPS frontend, application authentication layer, or explicit EC2 IMDSv2 settings are defined.
- `.gitignore` currently excludes the Terraform provider lock file.

## 🗺️ Next Steps

1. Pin the AMI, vLLM/dependency versions, and model revision as a tested combination; retain the Terraform lock file.
2. Move model startup and the service unit into a parameterized bootstrap.
3. Finish EMF declarations, add inference dashboard widgets, and define useful alarms.
4. Separate model storage from the instance lifecycle.
5. Migrate state to a separately managed remote backend.
6. Parameterize remaining account/region values and tighten metadata/access settings.
7. Add repeatable API/load tests and document throughput, latency, and GPU-memory behavior.

---

**Purpose:** Learn the full lifecycle of an EC2-based inference host — **provision → install → start a model → test the API → observe → destroy**.
References: [vLLM OpenAI-compatible server](https://docs.vllm.ai/en/latest/serving/online_serving/openai_compatible_server/), [CloudWatch Agent](https://docs.aws.amazon.com/AmazonCloudWatch/latest/monitoring/Install-CloudWatch-Agent.html), and the source files linked above.
