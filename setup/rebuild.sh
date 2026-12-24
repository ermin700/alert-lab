#!/usr/bin/env bash
# Rebuilds the whole platform on a fresh Ubuntu machine.
set -euo pipefail
start=$(date +%s)

# Istio takes the place of k3s's built-in Traefik.
sudo mkdir -p /etc/rancher/k3s
printf 'disable:\n  - traefik\n' | sudo tee /etc/rancher/k3s/config.yaml > /dev/null
curl -sfL https://get.k3s.io | sh -
mkdir -p ~/.kube
sudo cp /etc/rancher/k3s/k3s.yaml ~/.kube/config
sudo chown "$(id -u):$(id -g)" ~/.kube/config
chmod 600 ~/.kube/config
export KUBECONFIG=~/.kube/config
until kubectl get nodes 2>/dev/null | grep -q ' Ready'; do sleep 2; done

command -v helm > /dev/null || sudo snap install helm --classic
export PATH=$PATH:/snap/bin
helm repo add prometheus-community https://prometheus-community.github.io/helm-charts
helm upgrade --install monitoring prometheus-community/kube-prometheus-stack \
  -n monitoring --create-namespace \
  --set kubeControllerManager.enabled=false \
  --set kubeScheduler.enabled=false \
  --set kubeProxy.enabled=false \
  --set kubeEtcd.enabled=false

helm repo add istio https://istio-release.storage.googleapis.com/charts
helm upgrade --install istio-base istio/base -n istio-system --create-namespace --set defaultRevision=default
helm upgrade --install istiod istio/istiod -n istio-system --set resources.requests.memory=512Mi --wait
helm upgrade --install istio-ingress istio/gateway -n istio-ingress --create-namespace --set service.type=LoadBalancer --wait

kubectl create namespace argocd
kubectl apply -n argocd --server-side --force-conflicts \
  -f https://raw.githubusercontent.com/argoproj/argo-cd/stable/manifests/install.yaml
kubectl patch configmap argocd-cmd-params-cm -n argocd --type merge -p '{"data":{"server.insecure":"true"}}'
kubectl rollout restart deployment argocd-server -n argocd
kubectl wait --for=condition=available --timeout=600s deployment --all -n argocd

# Secrets are not in git, so they are the only part made by hand.
kubectl create namespace day4
kubectl create secret generic postgres-admin -n day4 \
  --from-literal=password="$(openssl rand -hex 16)"
kubectl create namespace backstage
read -rsp "GitHub token for Backstage (Enter to skip): " token; echo
kubectl create secret generic backstage-secrets -n backstage \
  --from-literal=GITHUB_TOKEN="${token:-none}"

kubectl apply -f https://raw.githubusercontent.com/ermin700/alert-lab/main/root.yaml
echo "Platform applied after $(( ($(date +%s) - start) / 60 )) minutes. Argo CD is now syncing everything."
