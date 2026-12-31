# GPU-Accelerated LLM Serving on AWS

A hands-on cloud engineering project that provisions an NVIDIA GPU instance with Terraform, deploys an open-source large language model with vLLM, and makes infrastructure and inference behavior observable through Amazon CloudWatch.

This repository documents an end-to-end implementation across cloud infrastructure, Linux system setup, model serving, and monitoring. It demonstrates practical work with AWS, Terraform, shell automation, systemd, GPU workloads, Prometheus metrics, and an OpenAI-compatible inference API.

![Python 3.13](https://img.shields.io/badge/Python-3.13-blue.svg) ![AWS EC2](https://img.shields.io/badge/AWS-EC2-orange.svg) ![Terraform](https://img.shields.io/badge/IaC-Terraform-7B42BC.svg) ![vLLM](https://img.shields.io/badge/LLM-vLLM-green.svg) ![NVIDIA](https://img.shields.io/badge/GPU-NVIDIA-76B900.svg)

## ✨ Project at a glance

- Provisions AWS networking, security, IAM, an EC2 Spot GPU instance, and CloudWatch dashboards with Terraform.
- Bootstraps the Linux host through EC2 user data, installs a pinned vLLM runtime, and configures a systemd service.
- Serves `Qwen/Qwen2.5-0.5B-Instruct` through an OpenAI-compatible API bound to the instance loopback interface.
- Collects GPU, host, and vLLM Prometheus metrics and displays them in two verified CloudWatch dashboards.
- Uses an SSH tunnel to access inference from a workstation without exposing the API port publicly.

[Architecture](#architecture) · [Implementation](#implementation) · [Dashboards](#verified-cloudwatch-dashboards) · [Deployment](#deployment) · [Operations](#operations) · [Troubleshooting](#troubleshooting)

### 🏁 Project Progress

| Milestone | Status |
| --- | --- |
| EC2 provisioning and automated bootstrap | ✅ Tested successfully on EC2 |
| Chat inference | ✅ Tested successfully with the localhost request below |
| Automatic startup | ✅ Verified across repeated Terraform rebuilds. systemd is enabled on boot. |
| CloudWatch and Prometheus monitoring | ✅ Verified in CloudWatch dashboards |

## Architecture

```mermaid
flowchart LR
    Dev[Developer workstation] -->|SSH tunnel| API[127.0.0.1:8000]
    subgraph AWS[Amazon Web Services · eu-central-1]
        subgraph VPC[Project VPC]
            subgraph Public[Public subnet · eu-central-1a]
                EC2[EC2 Spot · g4dn.xlarge]
                Boot[cloud-init + Bash bootstrap]
                Unit[systemd · vLLM service]
                Model[Qwen2.5 0.5B Instruct]
                Agent[CloudWatch Agent]
                EC2 --> Boot --> Unit --> Model
                Model --> API
                Model -->|/metrics| Agent
                GPU[NVIDIA GPU + host metrics] --> Agent
            end
        end
        Agent -->|EMF logs and metrics| CW[Amazon CloudWatch]
        CW --> Resource[EC2 and GPU dashboard]
        CW --> Inference[vLLM inference dashboard]
        Role[IAM instance profile] -. permissions .-> Agent
    end
```

Terraform defines public subnets in `eu-central-1a`, `eu-central-1b`, and `eu-central-1c`, plus private subnets. The GPU instance runs in the public subnet in `eu-central-1a` so it can download packages and model weights. Its root EBS volume is encrypted and deleted when the Spot instance is terminated. The API listens on `127.0.0.1:8000`; remote access uses SSH forwarding.

## Implementation

### Cloud infrastructure and Terraform

- Define a VPC, subnet layout, route tables, internet gateway, and SSH security group.
- Provision a GPU-backed EC2 Spot instance and encrypted gp3 root storage.
- Require IMDSv2 and assign an instance profile with CloudWatch agent permissions.
- Express resource dependencies so the instance waits for its IAM policy attachments and public route association.
- Manage CloudWatch dashboards as Terraform resources and render the inference dashboard using the configured model ID.
- Run Terraform plans against live AWS state. The latest plan reported no changes.

### Linux host automation and operations

- Use cloud-init and a Bash bootstrap script to install and configure the runtime.
- Create a Python 3.13 environment with `uv`, install the pinned vLLM version, and check CUDA availability.
- Configure a systemd service to run vLLM as `ec2-user`, start on boot, and retry failed starts.
- Use `cloud-init`, `journalctl`, service status, and GPU tools to inspect startup and runtime behavior.

### LLM serving

- Run Qwen2.5 0.5B Instruct on an NVIDIA GPU instance using vLLM.
- Expose the familiar `/v1/models` and `/v1/chat/completions` endpoints.
- Configure model ID, host, port, precision, GPU memory utilization, and context length in one file.
- Reach the API through an SSH tunnel while keeping port 8000 closed to direct public traffic.

### Monitoring and observability

- Collect GPU utilization, memory, temperature, power, host memory, and EC2 metrics.
- Scrape the vLLM `/metrics` endpoint every 60 seconds and publish selected inference metrics with CloudWatch Embedded Metric Format.
- Visualize token throughput, running and waiting requests, KV cache usage, prefix cache activity, completed requests, and preemptions.
- Confirmed that both CloudWatch dashboards receive data during inference traffic.

## 📈 Observability and metric guide

The CloudWatch Agent collects GPU and host-memory measurements every 60 seconds. It scrapes vLLM at `127.0.0.1:8000/metrics` on the same interval, with a 10-second timeout. The Prometheus configuration keeps the nine selected vLLM series, and the EMF processor publishes them in the `vLLM/Inference` namespace with `job` and `model_name` dimensions. Resource measurements are published in `GPU/vLLM`.

### 🖥️ Host and GPU metrics

| Metric | What it tells you | How to read it |
| --- | --- | --- |
| GPU utilization | How busy the GPU compute engine is | Repeated high values during requests can indicate sustained compute load. Low values may mean the model is idle or waiting on another resource. |
| GPU memory controller utilization | How busy GPU memory operations are | Useful alongside GPU utilization to distinguish compute activity from memory traffic. |
| GPU memory total, used, and free | Device memory capacity and current allocation | Watch used memory and remaining headroom when loading a model or increasing context length. |
| GPU temperature | Reported GPU temperature | A trend that rises during sustained work can reveal thermal pressure. |
| GPU power draw | Current GPU power use | Changes with workload and GPU activity. |
| Host memory total, used, available, and used percent | Linux system RAM pressure | Available memory matters for the OS, model loading, and supporting processes. |
| EC2 CPU and network in/out | Instance-level CPU and network activity | Helps identify host-side pressure and unexpected network transfer. |
| EC2 status checks | Instance and underlying AWS host health | A nonzero failed check indicates an infrastructure or operating-system health issue. |

### 🤖 vLLM inference metrics

| Dashboard metric | Source series | What it tells you |
| --- | --- | --- |
| Prompt tokens/s | `vllm:prompt_tokens_total` | Prompt processing throughput, calculated as the change in prompt tokens over a 60-second period. |
| Generation tokens/s | `vllm:generation_tokens_total` | Output generation throughput, calculated as the change in generated tokens over a 60-second period. |
| Running requests | `vllm:num_requests_running` | Requests currently being processed by the engine. A sustained rise can indicate growing concurrency. |
| Waiting requests | `vllm:num_requests_waiting` | Requests waiting for execution. A persistent queue can indicate demand exceeds current serving capacity. |
| KV cache usage | `vllm:kv_cache_usage_perc` | Fraction of the KV cache in use, displayed as a percentage. High sustained use can constrain additional concurrent or long-context requests. |
| Prefix cache hit ratio | `vllm:prefix_cache_hits_total` divided by `vllm:prefix_cache_queries_total` | Share of prefix-cache lookups that found reusable cached data. It can remain at zero when requests do not share prefixes. |
| Completed requests/s | `vllm:request_success_total` | Successful request counter converted to a per-second rate over the 60-second period. |
| Request preemptions/min | `vllm:num_preemptions_total` | Preemption counter converted to a per-minute rate. Nonzero activity can indicate scheduling or memory pressure and is worth correlating with queue and cache usage. |
| Prefix cache queries and hits/min | Prefix query and hit counters | Shows cache lookup activity and successful reuse over time. |

The `*_total` series are counters. Their dashboard rates are derived from the increase during each period, so a chart can return to zero when there is no new traffic. `num_requests_running`, `num_requests_waiting`, and `kv_cache_usage_perc` are gauges that describe the sampled state. CloudWatch samples at 60-second intervals, so short spikes can be averaged or missed.

### 🔎 Reading the screenshots

The captured inference dashboard shows prompt and generation throughput during requests, short periods with a running request, and completed-request activity. KV cache use and prefix-cache hit ratio are flat at zero in this sample. That is a workload observation for this interval, not proof that those metrics are unavailable. To exercise prefix caching, send repeated requests with a shared prompt prefix and compare query and hit counters over multiple scrape intervals.

## Verified CloudWatch dashboards

The screenshots below show the resource dashboard and vLLM inference dashboard receiving data in `eu-central-1`. Some cache-related series are zero in the captured interval, which depends on the requests sent during that period.

### Dashboard inventory

![CloudWatch dashboard list with resource and inference dashboards](docs/images/cloudwatch-dashboards.png)

### EC2 and GPU resources

![EC2 CPU, system memory, network, GPU utilization, temperature, and power metrics](docs/images/ec2-gpu-monitoring-top.png)

![EC2 status checks, GPU memory, system memory, and CPU metrics](docs/images/ec2-gpu-monitoring-detail.png)

### vLLM inference

![vLLM generation throughput, prompt throughput, running and waiting requests, and KV cache metrics](docs/images/vllm-inference-top.png)

![vLLM prefix cache, completed request, and preemption metrics](docs/images/vllm-inference-detail.png)

## 🧰 Technology

| Area | Tools and services |
| --- | --- |
| Cloud | AWS EC2, VPC, IAM, EBS, CloudWatch, S3, DynamoDB |
| Infrastructure as code | Terraform and AWS provider |
| Host automation | Amazon Linux compatible `dnf`, cloud-init, Bash, systemd |
| Model serving | Python 3.13, uv, vLLM, Hugging Face model weights |
| Observability | NVIDIA metrics, Prometheus scrape configuration, CloudWatch Agent, EMF |
| Access | SSH, EC2 security groups, local port forwarding |

## 🗂️ Repository layout

```text
.
├── README.md
├── docs/images/                 # Verified CloudWatch dashboard screenshots
├── scripts/
│   ├── model.cfg                # Model and server configuration
│   ├── requirements.txt         # Pinned vLLM dependency
│   └── userdata.sh              # Host bootstrap and monitoring setup
└── terraform/
    ├── main.tf                  # VPC, EC2, IAM, and user data
    ├── monitoring.tf            # CloudWatch dashboard resources
    ├── test_gpu_ec2.json        # EC2 and GPU resource dashboard definition
    ├── vllm_inference.json      # Inference dashboard definition
    ├── security-groups.tf       # SSH ingress rules
    ├── terraform.tf             # Provider and state configuration
    ├── variables.tf             # Environment and AWS settings
    └── outputs.tf               # Deployment outputs
```

## Deployment

### 📋 Prerequisites

Run Terraform **1.16.4** from the repository root. The defaults target `eu-central-1` and require AWS credentials with provisioning permissions, Spot quota and capacity for a `g4dn.xlarge` in `eu-central-1a`, and an SSH client.

Before deploying, check the following settings.

- [AWS settings](terraform/variables.tf) use Windows paths under `C:/Users/tom/.aws/`. Override `shared_config_files` and `shared_credentials_files` if needed.
- [EC2 settings](terraform/main.tf) reference key pair `ff-ec2-key` and AMI `ami-01450836fcc589c97`. Have the matching private key available. A replacement image needs `dnf`, the `ec2-user` account and working NVIDIA drivers.
- [Terraform settings](terraform/terraform.tf) store state locally at `terraform/mystate/terraform.tfstate`. Keep this file for updates and cleanup. Terraform also provisions an S3 bucket and DynamoDB table for an optional remote backend. If the bucket name is taken, choose a unique `vpc_name` before applying.

### 🛠️ Installation

#### 1. Deploy the GPU instance

```sh
terraform -chdir=terraform init
terraform -chdir=terraform validate
terraform -chdir=terraform plan
terraform -chdir=terraform apply
terraform -chdir=terraform output -raw test_gpu_ec2_public_ip
```

The last command prints a full SSH command. Adjust the private key path before running it. The [security group](terraform/security-groups.tf) allows SSH from the public IPv4 address detected when Terraform runs. The instance downloads packages and model weights through its public subnet. The private subnets have no NAT gateway.

#### 2. Follow installation and startup logs

Terraform can finish while cloud-init is still installing packages. Connect over SSH and run these checks **on the EC2 instance**.

Run one command at a time. Press **Ctrl+C** to exit a live log without stopping the installation or service.

| Command | What to look for |
| --- | --- |
| `sudo tail -f /var/log/cloud-init-output.log` | Cloud-init progress and errors launching the bootstrap script |
| `sudo tail -f /var/log/user-data.log` | Package installation, CUDA checks and the final `user-data completed` message |
| `sudo journalctl -u vllm.service -f` | Model loading, API startup and runtime errors after the service starts |

#### 3. Verify NVIDIA GPU and vLLM

Wait for cloud-init to finish, then check the GPU, service and API.

```bash
sudo cloud-init status --wait
sudo tail -n 50 /var/log/user-data.log
nvidia-smi
systemctl status vllm.service --no-pager
curl -fsS http://localhost:8000/v1/models
```

The service can be active while the model is loading. If the API is unavailable, follow startup with `sudo journalctl -u vllm.service -f`. Wait for the model list to include `Qwen/Qwen2.5-0.5B-Instruct`.

### ▶️ Model configuration and inference

#### Qwen2.5-0.5B-Instruct

The bootstrap script starts the model for you. Check the settings in [scripts/model.cfg](scripts/model.cfg) before deploying.

```dotenv
MODEL=Qwen/Qwen2.5-0.5B-Instruct
HOST=127.0.0.1
PORT=8000
DTYPE=half
GPU_MEMORY_UTILIZATION=0.75
MAX_MODEL_LEN=1024
```

#### Test chat completions endpoint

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

#### 💻 Connect from your workstation

To use the API from your workstation, open an SSH tunnel in a separate terminal. Replace the key path and public IP and leave the session open.

```sh
ssh -i /path/to/ff-ec2-key.pem -N -L 8000:127.0.0.1:8000 ec2-user@PUBLIC_IP
```

Local clients can now use `http://127.0.0.1:8000/v1` without opening port 8000 in the security group.

### 🧠 Run a Larger Model

`Qwen/Qwen2.5-7B-Instruct` is a useful next step for testing instruction-following chat workloads. Ensure your GPU has sufficient VRAM before starting it.

For an optional 7B experiment, set `MODEL=Qwen/Qwen2.5-7B-Instruct` in [scripts/model.cfg](scripts/model.cfg) and update the chat request to match. Check GPU memory before deploying. The 7B model has not been verified on this setup.

#### Change the model or runtime

Terraform embeds three files in EC2 user data.

| File | Purpose |
| --- | --- |
| [scripts/model.cfg](scripts/model.cfg) | Model ID, host, port, precision, GPU memory utilization and context length |
| [scripts/requirements.txt](scripts/requirements.txt) | Pins `vllm==0.36.0` |
| [scripts/userdata.sh](scripts/userdata.sh) | Configures CloudWatch, creates the Python 3.13 environment with uv, verifies CUDA and installs the systemd unit |

The default model uses `half` precision, a GPU memory utilization target of `0.75` and a maximum context length of 1,024 tokens shared between the prompt and response. If you change the port, update the Prometheus target in the bootstrap script and the client examples too.

**Changes to rendered user data trigger instance replacement on apply.** Review the plan first. The encrypted 60 GiB gp3 root volume is deleted on termination, including local model caches and logs. Copy anything you need before replacing the instance.

## Operations

### ⚙️ Run vLLM as a Service

The bootstrap script creates `/etc/systemd/system/vllm.service` and runs it as `ec2-user` from `/home/ec2-user/vllm`. The service reads its settings from `/home/ec2-user/vllm/model.cfg`.

#### Manage the service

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

#### 🔄 Automatic startup and recovery

Repeated `terraform destroy` and `terraform apply` cycles confirmed that new instances install and start vLLM automatically. On subsequent boots, systemd is configured to start `vllm.service` and retry failed starts after 15 seconds.

After a reboot, use `sudo journalctl -u vllm -b` to inspect startup and `curl -fsS http://127.0.0.1:8000/v1/models` to confirm the model is ready.

### 📊 CloudWatch GPU Monitoring

Terraform waits for the public route table association and both EC2 role policy attachments (`CloudWatchAgentServerPolicy` and `CloudWatchReadOnlyAccess`) before launching the instance. The [bootstrap script](scripts/userdata.sh) installs the agent and writes its GPU, host memory and Prometheus configuration.

#### Verify CloudWatch Agent

```bash
sudo /opt/aws/amazon-cloudwatch-agent/bin/amazon-cloudwatch-agent-ctl \
  -m ec2 \
  -a status

sudo systemctl status amazon-cloudwatch-agent

sudo tail -f \
  /opt/aws/amazon-cloudwatch-agent/logs/amazon-cloudwatch-agent.log
```

#### Check Prometheus and CloudWatch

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

### 🧰 Operational Commands

| Command | Description |
|---|---|
| `nvidia-smi` | Show GPU health, utilization, VRAM usage, and processes |
| `sudo systemctl status vllm.service` | Check vLLM service state |
| `sudo journalctl -u vllm.service -f` | Stream vLLM systemd logs |
| `sudo tail -f /var/log/user-data.log` | Follow the bootstrap script |
| `sudo systemctl restart vllm.service` | Restart the vLLM server |
| `sudo systemctl status amazon-cloudwatch-agent` | Check CloudWatch Agent state |
| `curl http://127.0.0.1:8000/v1/models` | Check vLLM API availability |

## Troubleshooting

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

## 🔐 Security and operational considerations

- The API is bound to loopback and accessed through SSH forwarding.
- SSH ingress is restricted to the public IPv4 address detected during Terraform execution.
- The instance uses an encrypted 60 GiB gp3 root volume and an IAM instance profile for CloudWatch.
- Spot interruption behavior is set to terminate the instance. The root volume and local model cache do not persist after termination.
- Review every Terraform plan before applying. Changes to rendered user data can replace the instance.
- The current deployment is a learning and demonstration environment. Production use would need additional access controls, durable state management, model and dependency pinning, and an availability strategy.

For shared access, consider a private subnet and an internal load balancer or reverse proxy with TLS, authentication and rate limits. Keep model access tokens out of user data and set a CloudWatch log retention policy.

## 💡 Skills demonstrated

This project provides concrete examples of working across cloud infrastructure and application runtime concerns:

- **AWS** — networking, EC2, IAM, EBS, Spot capacity, CloudWatch metrics, and dashboards.
- **Terraform** — infrastructure resources, dependencies, templates, plan review, and state handling.
- **Linux** — host bootstrap, package installation, systemd service management, logs, GPU diagnostics, and operational troubleshooting.
- **LLM infrastructure** — GPU-backed vLLM serving, model configuration, API access, and inference telemetry.
- **Observability** — Prometheus scraping, metric selection, EMF publishing, and dashboard interpretation.

## 🔧 Customization ideas

- Replace `Qwen/Qwen2.5-0.5B-Instruct` with your preferred Hugging Face model.
- Add a reverse proxy such as NGINX with TLS and authentication.
- Add CloudWatch alarms for GPU temperature, GPU utilization, and VRAM pressure.
- Store Hugging Face model cache on a dedicated gp3 EBS volume.

## 🧹 Clean Up

Review the destroy plan before removing the deployment.

```sh
terraform -chdir=terraform plan -destroy
terraform -chdir=terraform destroy
```

Stopping vLLM leaves EC2 running. Keep local state until teardown finishes. Check for retained object versions if S3 bucket deletion fails, and review agent-created CloudWatch log groups separately.

## 🗺️ Next Steps

- Add alarms for persistent request queues and GPU memory pressure.
- Pin the model revision and transitive dependencies, and retain the Terraform provider lock file.
- Parameterize the remaining regional settings and move state to a separately managed backend.
- Measure throughput, latency and GPU memory use with repeatable load tests.

## 📜 License

This project is provided as-is for educational, experimental, and internal platform-engineering use.
