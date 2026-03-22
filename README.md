
# Local Uyuni Server Deployment on RKE2

### Prerequisites

Install the necessary tools and set execution permissions for the scripts:

```bash
sudo zypper install git-core podman make jq helm
chmod +x local-container-builder.sh ./setup-rke2/*.sh
```

Note: The following step assumes that `UYUNI_REPO_PATH` in your `.env` file points to `../uyuni`. Adjust the path if your local directory structure is different.
```sh
cd ..
git clone https://github.com/uyuni-project/uyuni.git
```


## Setup RKE2 for uyuni server

### 1. Disable and stop firewalld

RKE2 may have connectivity issues if `firewalld` is active. For more details, see:
- https://docs.rke2.io/known_issues
```bash
sudo systemctl disable --now firewalld
```

### 2. Edit CoreDNS Configuration

Configure CoreDNS to resolve your local Uyuni domain:
```bash
kubectl edit configmap rke2-coredns-rke2-coredns -n kube-system
```

```yaml
# ...
    Corefile: |
      .:53 {
          errors
          health
          ready
          kubernetes cluster.local in-addr.arpa ip6.arpa {
            pods insecure
            fallthrough in-addr.arpa ip6.arpa
          }
          # --- ADD THE FOLLOWING ---
          hosts {
            <Host Machine IP> uyuni-test.example.com
            fallthrough
          }
          # --- END OF ADDITION ---
          prometheus :9153
          forward . /etc/resolv.conf
# ...
```

### 3. Configure Ingress (Traefik)
- https://docs.rke2.io/networking/networking_services#ingress-controller
- https://docs.rke2.io/reference/ingress_migration
- https://github.com/uyuni-project/uyuni-charts

1. Apply Traefik configuration for the K8s Ingress:
```bash
./setup-rke2/rke2-traefik-config.sh
```

2. Expose required non-HTTP ports for Uyuni:
```bash
./setup-rke2/uyuni-traefik.sh
```
### 4. Storage and Certificate Management

Set up the Local Path Provisioner:
```bash
./setup-rke2/local-path-storage.sh
```

Install `cert-manager` and `trust-manager`:
- https://cert-manager.io/docs/installation/helm/
- https://cert-manager.io/docs/trust/trust-manager/installation/
```bash
./setup-rke2/cert-and-trust-manager.sh
```


## Build and use uyuni containers locally

### 1. Configure Environment Variables
Copy the example template and edit the `.env` file:
```bash
cp .env.example .env
vim .env
```

### 2. Build Container Images
Build the Uyuni server images from source:
```bash
make build-images
```

### 3. Import Images to RKE2
Import the locally built images into the RKE2 cluster:
```bash
make ctr-import-images
```


## Deploy server-selfsigned
For more details, refer to the [server-selfsigned chart](https://github.com/uyuni-project/uyuni-charts/tree/main/server-selfsigned) documentation.

```bash
cd server-selfsigned
helm dependency build
helm install uyuni . --namespace uyuni --create-namespace
```
