#!/bin/sh
helm repo add jetstack https://charts.jetstack.io
helm repo update

helm install cert-manager jetstack/cert-manager \
  --namespace cert-manager \
  --create-namespace \
  --version v1.20.0 \
  --set crds.enabled=true

helm install trust-manager jetstack/trust-manager \
  --namespace cert-manager

kubectl get pods -n cert-manager
