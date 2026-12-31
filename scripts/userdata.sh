#!/bin/bash
set -euo pipefail          # removed -x for cleaner logs (optional)

# Simple, reliable logging that works under cloud-init
exec >> /var/log/user-data.log 2>&1
echo "=== user-data started at $(date -Is) ==="
# cloudwatch log - /opt/aws/amazon-cloudwatch-agent/logs/amazon-cloudwatch-agent.log

CONFIG_PATH="/opt/aws/amazon-cloudwatch-agent/etc/amazon-cloudwatch-agent.json"
AGENT_CTL="/opt/aws/amazon-cloudwatch-agent/bin/amazon-cloudwatch-agent-ctl"
PROMETHEUS_CONFIG_PATH="/opt/aws/amazon-cloudwatch-agent/etc/prometheus.yaml"

dnf install -y amazon-cloudwatch-agent

cat > "$CONFIG_PATH" <<'EOF'
{
  "agent": {
    "metrics_collection_interval": 60
  },
  "metrics": {
    "namespace": "GPU/vLLM",
    "append_dimensions": {
      "InstanceId": "${aws:InstanceId}",
      "InstanceType": "${aws:InstanceType}"
    },
    "metrics_collected": {
      "nvidia_gpu": {
        "measurement": [
          "utilization_gpu",
          "utilization_memory",
          "memory_total",
          "memory_used",
          "memory_free",
          "temperature_gpu",
          "power_draw"
        ],
        "metrics_collection_interval": 60
      },
      "mem": {
        "measurement": [
          "mem_used_percent",
          "mem_available",
          "mem_used",
          "mem_total"
        ],
        "metrics_collection_interval": 60
      }
    }
  },
  "logs": {
    "metrics_collected": {
      "prometheus": {
        "log_group_name": "/aws/ec2/vllm-metrics",
        "prometheus_config_path": "/opt/aws/amazon-cloudwatch-agent/etc/prometheus.yaml",
        "emf_processor": {
          "metric_namespace": "vLLM/Inference",
          "metric_declaration_dedup": true,
          "metric_declaration": [
            {
              "source_labels": ["job"],
              "label_matcher": "^vllm$",
              "dimensions": [
                ["job", "model_name"]
              ],
              "metric_selectors": [
                "^vllm:num_requests_running$",
                "^vllm:num_requests_waiting$",
                "^vllm:kv_cache_usage_perc$",
                "^vllm:prefix_cache_queries_total$",
                "^vllm:prefix_cache_hits_total$",
                "^vllm:prompt_tokens_total$",
                "^vllm:generation_tokens_total$",
                "^vllm:request_success_total$",
                "^vllm:num_preemptions_total$"
              ]
            }
          ]
        }
      }
    }
  }
}
EOF

cat > "$PROMETHEUS_CONFIG_PATH" <<'EOF'
global:
  scrape_interval: 60s
  scrape_timeout: 10s

scrape_configs:
  - job_name: 'vllm'
    metrics_path: '/metrics'

    static_configs:
      - targets: ['127.0.0.1:8000']

    metric_relabel_configs:
      - source_labels: [__name__]
        regex: 'vllm:(num_requests_running|num_requests_waiting|kv_cache_usage_perc|prefix_cache_queries_total|prefix_cache_hits_total|prompt_tokens_total|generation_tokens_total|request_success_total|num_preemptions_total)'
        action: keep
EOF



"$AGENT_CTL" \
  -a fetch-config \
  -m ec2 \
  -c "file:$CONFIG_PATH" \
  -s

systemctl enable amazon-cloudwatch-agent
systemctl restart amazon-cloudwatch-agent

#sudo cloud-init status --long
#sudo cat /var/log/cloud-init-output.log
#sudo cat /var/log/user-data.log
#sudo journalctl -u cloud-final -b --no-pager

### VLLM installation ###

echo "=== vLLM installation ==="

# Install system dependencies
dnf install -y \
  python3.13 python3.13-devel \
  git gcc gcc-c++

# Prepare directories
mkdir -p \
  /home/ec2-user/vllm \
  /home/ec2-user/tmp \
  /home/ec2-user/.cache/uv \
  /home/ec2-user/.cache/huggingface

# Create requirements file
cat > /home/ec2-user/vllm/requirements.txt <<'EOF'
__REQUIREMENTS__
EOF

# Set ownership
chown -R ec2-user:ec2-user \
  /home/ec2-user/vllm \
  /home/ec2-user/tmp \
  /home/ec2-user/.cache

# Install uv and vLLM as ec2-user
sudo -H -u ec2-user bash -lc '
  set -euo pipefail

  # Environment variables
  export PATH="$HOME/.local/bin:$PATH"
  export TMPDIR=/home/ec2-user/tmp
  export UV_CACHE_DIR=/home/ec2-user/.cache/uv
  export UV_NO_MODIFY_PATH=1

  # Install uv
  curl -LsSf https://astral.sh/uv/install.sh | sh

  cd /home/ec2-user/vllm

  # Create virtual environment
  uv venv --python /usr/bin/python3.13 .venv
  source .venv/bin/activate

  # Install Python dependencies
  uv pip install \
    --requirements requirements.txt \
    --torch-backend=auto

  # Verify dependencies
  uv pip check

  # Verify installation
  uv --version
  python --version
  nvidia-smi
  vllm --help >/dev/null

  python -c "import torch; print(\"PyTorch:\", torch.__version__)"
  python -c "import torch; print(\"CUDA runtime:\", torch.version.cuda)"
  python -c "import torch; assert torch.cuda.is_available(), \"CUDA unavailable\"; print(\"GPU:\", torch.cuda.get_device_name(0))"
  python -c "import vllm; print(\"vLLM:\", vllm.__version__)"

  # Save installed package versions
  uv pip freeze > requirements.lock.txt

  echo "=== vLLM installation completed ==="
'

### vLLM model configuration ###

echo "=== vLLM model configuration ==="

cat > /home/ec2-user/vllm/model.cfg <<'EOF'
__MODEL_CONFIG__
EOF

chown ec2-user:ec2-user /home/ec2-user/vllm/model.cfg
chmod 644 /home/ec2-user/vllm/model.cfg

### VLLM systemd config ###

echo "=== vLLM systemd configuration ==="

cat > /etc/systemd/system/vllm.service <<'EOF'
[Unit]
Description=vLLM Inference Server
Wants=network-online.target
After=network-online.target

[Service]
Type=simple
User=ec2-user
Group=ec2-user
WorkingDirectory=/home/ec2-user/vllm
EnvironmentFile=/home/ec2-user/vllm/model.cfg

Environment="HOME=/home/ec2-user"
Environment="HF_HOME=/home/ec2-user/.cache/huggingface"
Environment="PYTHONUNBUFFERED=1"
Environment="PATH=/home/ec2-user/vllm/.venv/bin:/usr/local/bin:/usr/bin"

ExecStart=/home/ec2-user/vllm/.venv/bin/vllm serve \
  $MODEL \
  --host $HOST \
  --port $PORT \
  --dtype $DTYPE \
  --gpu-memory-utilization $GPU_MEMORY_UTILIZATION \
  --max-model-len $MAX_MODEL_LEN

Restart=on-failure
RestartSec=15
TimeoutStopSec=120

StandardOutput=journal
StandardError=journal

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
systemctl enable --now vllm.service

echo "=== user-data completed at $(date -Is) ==="