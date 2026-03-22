#!/bin/sh
sudo tee /etc/rancher/rke2/config.yaml << 'EOF'
ingress-controller: traefik
EOF

sudo tee /var/lib/rancher/rke2/server/manifests/rke2-traefik-config.yaml << 'EOF'
apiVersion: helm.cattle.io/v1
kind: HelmChartConfig
metadata:
  name: rke2-traefik
  namespace: kube-system
spec:
  valuesContent: |-
    logs:
      general:
        level: "DEBUG"
EOF

sudo tee /var/lib/rancher/rke2/server/manifests/rke2-traefik-config.yaml << 'EOF'
apiVersion: helm.cattle.io/v1
kind: HelmChartConfig
metadata:
  name: rke2-traefik
  namespace: kube-system
spec:
  valuesContent: |-
    providers:
      kubernetesGateway:
        enabled: true
EOF

sudo systemctl restart rke2-server
