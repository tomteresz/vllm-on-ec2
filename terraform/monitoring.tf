resource "aws_observabilityadmin_telemetry_enrichment" "resource_tags_telemetry" {
  region = "eu-central-1"
}

resource "aws_cloudwatch_dashboard" "test_gpu_ec2" {
  dashboard_name = "CloudWatch-Dashboard-4-test-gpu-ec2-resource"

  dashboard_body = file("${path.module}/test_gpu_ec2.json")
}

resource "aws_cloudwatch_dashboard" "vllm_inference" {
  dashboard_name = "CloudWatch-Dashboard-vLLM-Inference"

  dashboard_body = templatefile("${path.module}/vllm_inference.json", {
    model_name = trimspace(regex(
      "(?m)^MODEL=(.+)$",
      file("${path.module}/../scripts/model.cfg")
    )[0])
  })
}