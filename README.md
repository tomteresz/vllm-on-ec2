# 🚀 vLLM on AWS EC2 GPU Instances

> A practical, Terraform-based setup for serving LLMs with vLLM on NVIDIA GPU EC2 instances such as `g4dn`, `g5`, and similar accelerated instances.

[![Python](https://img.shields.io/badge/Python-3.13-blue.svg)](https://www.python.org/)
[![AWS](https://img.shields.io/badge/AWS-EC2-orange.svg)](https://aws.amazon.com/ec2/)
[![vLLM](https://img.shields.io/badge/LLM-vLLM-green.svg)](https://docs.vllm.ai/)
[![GPU](https://img.shields.io/badge/GPU-NVIDIA-76B900.svg)](https://www.nvidia.com/)

---

## 🚀 Overview

This guide installs and runs **vLLM** on an AWS EC2 instance with an NVIDIA GPU. vLLM exposes an OpenAI-compatible API, allowing applications to call completion and chat-completion endpoints using familiar API patterns.

### 🏁 Project Progress

| Milestone | Status |
| --- | --- |
| EC2 provisioning and automated bootstrap | ✅ Tested successfully on EC2 |
| Chat inference | ✅ Tested successfully with the localhost request below |
| Automatic startup after reboot | 🔎 Service enabled, reboot test pending |
| CloudWatch and Prometheus monitoring | ✅ Verified in CloudWatch dashboards |

## ✨ Key Features

- **GPU-accelerated inference** — Run Qwen2.5 on a `g4dn.xlarge` Spot instance.
- **Automated installation** — Terraform passes the bootstrap script, model settings and pinned vLLM version to cloud-init.
- **OpenAI-compatible API** — Test chat completions on `127.0.0.1:8000`.
- **Persistent service** — systemd starts vLLM on boot and retries failed starts after 15 seconds.
- **CloudWatch monitoring** — Collect GPU and memory metrics and scrape vLLM's Prometheus endpoint.

## 🏗️ Architecture

Terraform creates public subnets in `eu-central-1a`, `eu-central-1b` and `eu-central-1c`. The GPU host uses the first subnet in `eu-central-1a` and an encrypted root volume. Terraform requires IMDSv2 and attaches an IAM role for CloudWatch. Use SSH for administration and tunnel API traffic to the loopback interface.

```text
Workstation  ── SSH tunnel ──►  EC2  ──►  vLLM on localhost:8000
                                            │
                                        /metrics
                                            ▼
CloudWatch   ◄────────────────────  CloudWatch Agent
```

## 📋 Prerequisites

Run Terraform **1.16.4** from the repository root. The defaults target `eu-central-1` and require AWS credentials with provisioning permissions, Spot quota and capacity for a `g4dn.xlarge` in `eu-central-1a`, and an SSH client.

Before deploying, check the following settings.

- [AWS settings](terraform/variables.tf) use Windows paths under `C:/Users/tom/.aws/`. Override `shared_config_files` and `shared_credentials_files` if needed.
- [EC2 settings](terraform/main.tf) reference key pair `ff-ec2-key` and AMI `ami-01450836fcc589c97`. Have the matching private key available. A replacement image needs `dnf`, the `ec2-user` account and working NVIDIA drivers.
- [Terraform settings](terraform/terraform.tf) store state locally at `terraform/mystate/terraform.tfstate`. Keep this file for updates and cleanup. Terraform also provisions an S3 bucket and DynamoDB table for an optional remote backend. If the bucket name is taken, choose a unique `vpc_name` before applying.

## 🛠️ Installation

### 1. Deploy the GPU instance

```sh
terraform -chdir=terraform init
terraform -chdir=terraform validate
terraform -chdir=terraform plan
terraform -chdir=terraform apply
terraform -chdir=terraform output -raw test_gpu_ec2_public_ip
```

The last command prints a full SSH command. Adjust the private key path before running it. The [security group](terraform/security-groups.tf) allows SSH from the public IPv4 address detected when Terraform runs. The instance downloads packages and model weights through its public subnet. The private subnets have no NAT gateway.

### 2. Follow installation and startup

Terraform can finish while cloud-init is still installing packages. Connect over SSH and run these checks **on the EC2 instance**.

Run one command at a time. Press **Ctrl+C** to exit a live log without stopping the installation or service.

| Command | What to look for |
| --- | --- |
| `sudo tail -f /var/log/cloud-init-output.log` | Cloud-init progress and errors launching the bootstrap script |
| `sudo tail -f /var/log/user-data.log` | Package installation, CUDA checks and the final `user-data completed` message |
| `sudo journalctl -u vllm.service -f` | Model loading, API startup and runtime errors after the service starts |

### 3. Verify NVIDIA GPU and vLLM

Wait for cloud-init to finish, then check the GPU, service and API.

```bash
sudo cloud-init status --wait
sudo tail -n 50 /var/log/user-data.log
nvidia-smi
systemctl status vllm.service --no-pager
curl -fsS http://localhost:8000/v1/models
```

The service can be active while the model is loading. If the API is unavailable, follow startup with `sudo journalctl -u vllm.service -f`. Wait for the model list to include `Qwen/Qwen2.5-0.5B-Instruct`.

## ▶️ Run a Test Model

### Qwen2.5-0.5B-Instruct

The bootstrap script starts the model for you. Check the settings in [scripts/model.cfg](scripts/model.cfg) before deploying.

```dotenv
MODEL=Qwen/Qwen2.5-0.5B-Instruct
HOST=127.0.0.1
PORT=8000
DTYPE=half
GPU_MEMORY_UTILIZATION=0.75
MAX_MODEL_LEN=1024
```

### Test chat completions endpoint

This request was tested on EC2. The `jq` filter prints the assistant's reply. Omit the pipe and filter to inspect the full JSON response.

```bash
curl -s http://localhost:8000/v1/chat/completions \
  -H "Content-Type: application/json" \
  -d '{
    "model": "Qwen/Qwen2.5-0.5B-Instruct",
    "messages": [{"role": "user", "content": "Hey, how are you doing?"}],
    "max_tokens": 512
  }' | jq -r '"\n" + .choices[0].message.content'
```

### 💻 Connect from your workstation

To use the API from your workstation, open an SSH tunnel in a separate terminal. Replace the key path and public IP and leave the session open.

```sh
ssh -i /path/to/ff-ec2-key.pem -N -L 8000:127.0.0.1:8000 ec2-user@PUBLIC_IP
```

Local clients can now use `http://127.0.0.1:8000/v1` without opening port 8000 in the security group.

## 🧠 Run a Larger Model

`Qwen/Qwen2.5-7B-Instruct` is a useful next step for testing instruction-following chat workloads. Ensure your GPU has sufficient VRAM before starting it.

For an optional 7B experiment, set `MODEL=Qwen/Qwen2.5-7B-Instruct` in [scripts/model.cfg](scripts/model.cfg) and update the chat request to match. Check GPU memory before deploying. The 7B model has not been verified on this setup.

### Change the model or runtime

Terraform embeds three files in EC2 user data.

| File | Purpose |
| --- | --- |
| [scripts/model.cfg](scripts/model.cfg) | Model ID, host, port, precision, GPU memory utilization and context length |
| [scripts/requirements.txt](scripts/requirements.txt) | Pins `vllm==0.36.0` |
| [scripts/userdata.sh](scripts/userdata.sh) | Configures CloudWatch, creates the Python 3.13 environment with uv, verifies CUDA and installs the systemd unit |

The default model uses `half` precision, a GPU memory utilization target of `0.75` and a maximum context length of 1,024 tokens shared between the prompt and response. If you change the port, update the Prometheus target in the bootstrap script and the client examples too.

**Changes to rendered user data trigger instance replacement on apply.** Review the plan first. The encrypted 60 GiB gp3 root volume is deleted on termination, including local model caches and logs. Copy anything you need before replacing the instance.

## 📊 CloudWatch GPU Monitoring

Terraform waits for the public route table association and both EC2 role policy attachments (`CloudWatchAgentServerPolicy` and `CloudWatchReadOnlyAccess`) before launching the instance. The [bootstrap script](scripts/userdata.sh) installs the agent and writes its GPU, host memory and Prometheus configuration.

### Verify CloudWatch Agent

```bash
sudo /opt/aws/amazon-cloudwatch-agent/bin/amazon-cloudwatch-agent-ctl \
  -m ec2 \
  -a status

sudo systemctl status amazon-cloudwatch-agent

sudo tail -f \
  /opt/aws/amazon-cloudwatch-agent/logs/amazon-cloudwatch-agent.log
```

### Check Prometheus and CloudWatch

The CloudWatch agent collects GPU and host memory metrics every 60 seconds and scrapes the local vLLM Prometheus endpoint at the same interval with a 10-second timeout. Run these checks on EC2 after sending inference requests.

```bash
curl -fsS http://127.0.0.1:8000/metrics | grep '^vllm:' | head
systemctl status amazon-cloudwatch-agent --no-pager
sudo tail -n 50 /opt/aws/amazon-cloudwatch-agent/logs/amazon-cloudwatch-agent.log
```

In CloudWatch, check for host metrics in `GPU/vLLM` and scrape events in the `/aws/ec2/vllm-metrics` log group. The agent selects nine Prometheus metrics for the `vllm` job and uses Embedded Metric Format (EMF) to publish them to `vLLM/Inference` with the dimensions `job` and `model_name`.

[Terraform](terraform/monitoring.tf) creates two dashboards with widgets for `eu-central-1`.

| Dashboard | What to check |
| --- | --- |
| [CloudWatch-Dashboard-4-test-gpu-ec2-resource](terraform/test_gpu_ec2.json) | CPU, RAM, network traffic, EC2 status checks, GPU utilization, VRAM, temperature and power draw |
| [CloudWatch-Dashboard-vLLM-Inference](terraform/vllm_inference.json) | Prompt and generation tokens per second, running and waiting requests, KV cache usage, prefix cache activity and hit ratio, completed requests and preemptions |

Both dashboards are receiving CloudWatch data. The screenshots below show the EC2 and GPU resource metrics and vLLM inference metrics during test traffic. The KV cache and prefix cache hit ratio remain at zero in this sample, which is expected when the workload does not reuse cached prefixes. Terraform reads `MODEL` from [scripts/model.cfg](scripts/model.cfg) when rendering the inference dashboard. Changing the model only on EC2 leaves dashboard widgets filtering for the previous model.

### Verified dashboards

Dashboard list in CloudWatch

![CloudWatch dashboard list](docs/images/cloudwatch-dashboards.png)

EC2 and GPU metrics

![EC2 and GPU monitoring dashboard, upper widgets](docs/images/ec2-gpu-monitoring-top.png)

![EC2 and GPU monitoring dashboard, lower widgets](docs/images/ec2-gpu-monitoring-detail.png)

vLLM inference metrics during test traffic

![vLLM inference dashboard, throughput and request metrics](docs/images/vllm-inference-top.png)

![vLLM inference dashboard, cache and completion metrics](docs/images/vllm-inference-detail.png)
## ⚙️ Run vLLM as a Service

The bootstrap script creates `/etc/systemd/system/vllm.service` and runs it as `ec2-user` from `/home/ec2-user/vllm`. The service reads its settings from `/home/ec2-user/vllm/model.cfg`.

### Manage the service

| Command | Action |
| --- | --- |
| `sudo systemctl status vllm` | Check service status and recent log entries |
| `sudo systemctl start vllm` | Start the service |
| `sudo systemctl stop vllm` | Stop the service |
| `sudo systemctl restart vllm` | Restart the service and reload the model |
| `sudo systemctl disable vllm` | Disable automatic startup on boot without stopping the running service |
| `sudo systemctl enable vllm` | Restore automatic startup on boot |
| `sudo journalctl -u vllm -f` | Follow live service logs |
| `sudo journalctl -u vllm -b` | Show service logs since the current EC2 boot |

### 🔄 Verify automatic startup

To verify boot recovery, reboot during a planned interruption, reconnect and repeat the model list and chat requests without manually starting vLLM. Systemd retries failed service starts after 15 seconds. A Spot interruption terminates the one-time instance, so use Terraform to provision a replacement.

## 🔐 Security Notes

- Keep vLLM bound to `127.0.0.1` unless it must be reached remotely.
- Do not expose TCP port `8000` publicly without authentication, TLS, rate limits, and network controls.
- Prefer private subnets, an internal ALB, API Gateway, or a reverse proxy for production access.
- Use a restrictive EC2 security group and allow port `8000` only from trusted sources.
- Consider an IAM role, private Hugging Face access token handling, encrypted EBS volumes, and CloudWatch log retention.

## 🧰 Operational Commands

| Command | Description |
|---|---|
| `nvidia-smi` | Show GPU health, utilization, VRAM usage, and processes |
| `sudo systemctl status vllm.service` | Check vLLM service state |
| `sudo journalctl -u vllm.service -f` | Stream vLLM systemd logs |
| `sudo tail -f /var/log/user-data.log` | Follow the bootstrap script |
| `sudo systemctl restart vllm.service` | Restart the vLLM server |
| `sudo systemctl status amazon-cloudwatch-agent` | Check CloudWatch Agent state |
| `curl http://127.0.0.1:8000/v1/models` | Check vLLM API availability |

## ⚠️ Troubleshooting

| Symptom | Checks |
| --- | --- |
| SSH times out | Verify Spot instance state, public IP, key and current client IP allowlist. |
| Virtual environment is missing | Check cloud-init and user data logs for agent or package failures. |
| API connection refused | Check `/health` on the host, model loading logs and SSH tunnel. |
| Prometheus scrape errors | Verify `/metrics` after startup. The agent starts before the model server. |
| Logs arrive without inference metrics | Inspect metric declarations, names, dimensions and agent errors. |

### `nvidia-smi` fails

```bash
nvidia-smi
sudo dmesg | grep -i nvidia
lsmod | grep nvidia
```

- Confirm that the instance type has an NVIDIA GPU.
- Confirm that compatible NVIDIA drivers are installed.
- Reboot after installing or upgrading NVIDIA drivers.

### vLLM cannot access GPU

```bash
source /home/ec2-user/vllm/.venv/bin/activate

python -c "import torch; print(torch.cuda.is_available())"
python -c "import torch; print(torch.cuda.get_device_name(0))"
```

Expected output:

```text
True
NVIDIA ...
```

### Out of memory errors

- If other processes need GPU memory, lower `GPU_MEMORY_UTILIZATION` from `0.75` and check the startup logs for available KV cache space.
- Reduce `MAX_MODEL_LEN`.
- Use a smaller model.
- Check current VRAM consumers with:

```bash
nvidia-smi
```

### vLLM service will not start

```bash
sudo systemctl status vllm.service
sudo journalctl -u vllm.service -n 100 --no-pager
sudo tail -n 100 /var/log/user-data.log
```

Common causes include:

- Wrong virtual-environment path
- Insufficient GPU memory
- Incorrect model name
- Missing NVIDIA drivers
- No outbound access to Hugging Face model downloads
- Permission issues reading the model configuration or writing to the model cache

## 📁 Project Structure

```text
.
├── README.md
├── scripts/
│   ├── model.cfg            # Model and server settings
│   ├── requirements.txt     # Pinned vLLM version
│   └── userdata.sh          # Cloud-init bootstrap and systemd service
└── terraform/
    ├── main.tf              # VPC, EC2, IAM and user data
    ├── monitoring.tf        # CloudWatch dashboards and telemetry
    ├── test_gpu_ec2.json    # EC2 and GPU dashboard
    ├── vllm_inference.json  # Model-specific inference dashboard
    ├── security-groups.tf   # SSH access
    ├── terraform.tf         # Providers and state backend
    ├── variables.tf         # AWS and environment settings
    └── outputs.tf           # SSH command and resource details
```

## 🔧 Customization Ideas

- Replace `Qwen/Qwen2.5-0.5B-Instruct` with your preferred Hugging Face model.
- Add a reverse proxy such as NGINX with TLS and authentication.
- Add CloudWatch alarms for GPU temperature, GPU utilization, and VRAM pressure.
- Store Hugging Face model cache on a dedicated gp3 EBS volume.

## 🧹 Clean Up

When you finish testing, review the destroy plan before confirming removal of the lab resources.

```sh
terraform -chdir=terraform plan -destroy
terraform -chdir=terraform destroy
```

Stopping vLLM leaves EC2 running. Keep local state until teardown finishes. Check for retained object versions if S3 bucket deletion fails, and review agent-created CloudWatch log groups separately.

## 🗺️ Next Steps

- Verify reboot recovery, confirm inference metrics reach the dashboard and add alarms.
- Pin the model revision and transitive dependencies, and retain the Terraform provider lock file.
- Parameterize the remaining regional settings and move state to a separately managed backend.
- Measure throughput, latency and GPU memory use with repeatable load tests.

## 📝 License

This project is provided as-is for educational, experimental, and internal platform-engineering use.

---

**Built with ❤️, NVIDIA GPUs, and a healthy respect for VRAM limits.**

*GPU says: "Me have memory. Please do not load a 70B model on a T4."* 🧠
