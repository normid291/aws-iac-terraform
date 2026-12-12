data "aws_ami" "amazon_linux" {
  most_recent = true
  owners      = ["amazon"]

  filter {
    name   = "name"
    values = ["al2023-ami-*-x86_64"]
  }

  filter {
    name   = "state"
    values = ["available"]
  }
}

# No key pair and no SSH port. The instance is administered through SSM
# Session Manager, which needs this role and nothing else.
resource "aws_iam_role" "ec2" {
  name = "${var.project_name}-ec2-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "ec2.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy_attachment" "ssm" {
  role       = aws_iam_role.ec2.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_instance_profile" "ec2" {
  name = "${var.project_name}-ec2-profile"
  role = aws_iam_role.ec2.name
}

resource "aws_instance" "web" {
  ami                    = data.aws_ami.amazon_linux.id
  instance_type          = var.instance_type
  subnet_id              = var.subnet_id
  vpc_security_group_ids = [var.security_group_id]

  # A public subnet plus a public address is the whole point: this is the
  # reachable web tier. The database is in a private subnet.
  associate_public_ip_address = true
  iam_instance_profile        = aws_iam_instance_profile.ec2.name

  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required" # IMDSv2 only
    http_put_response_hop_limit = 1
  }

  user_data = <<-EOF
    #!/bin/bash
    set -euo pipefail
    dnf install -y httpd
    systemctl enable --now httpd
    cat > /var/www/html/index.html <<'HTML'
    <!doctype html>
    <html lang="en">
    <head><meta charset="utf-8"><title>Provisioned by Terraform</title></head>
    <body style="font-family:system-ui;max-width:40rem;margin:4rem auto">
      <h1>Provisioned by Terraform</h1>
      <p>This instance, its network and the database behind it were created by
      <code>terraform apply</code>, not by hand.</p>
    </body>
    </html>
    HTML
    EOF

  tags = {
    Name = "${var.project_name}-web"
  }

  # Replacing the instance on every user_data change is the default and is
  # correct here, but say so rather than let it surprise a reader.
  user_data_replace_on_change = true
}
