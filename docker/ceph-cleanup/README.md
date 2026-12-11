# Ceph cleanup
This python script will cleanup ceph orphaned data in the kubernetes pool. AKA: it deletes data that is not in the prod kubernetes cluster as pv or volume snapshots

## Running
```bash
# Create ceph credentials (or run 'caps' if key already exists)
ceph auth get-or-create client.k8s-cleaner \
  mon 'profile rbd' \
  osd 'profile rbd pool=osd' \
  osd 'profile rbd pool=cephfs_data' \
  mgr 'allow *'

# Build docker image
docker build -t ceph-cleaner docker/ceph-cleanup

# Run script
docker run -it --rm \
  -v ./tofu/proxmox/talos/result/kube-config-prod.yaml:/root/.kube/config \
  ceph-cleaner
```

## Credentials

`ceph.conf` and the `client.k8s-cleaner` keyring are **not baked into the image**
— they are generated on the cluster, live in a gitignored `result/` directory,
and are mounted at runtime:

```bash
mkdir -p result
cp /etc/ceph/ceph.conf result/ceph.conf
# save the keyring for client.k8s-cleaner as result/ceph.client.k8s-cleaner.keyring

docker run -it --rm \
  -v ./tofu/proxmox/talos/result/kube-config-prod.yaml:/root/.kube/config:ro \
  -v "$PWD/result:/app/result:ro" \
  ceph-cleaner --rbd-pool osd --dry-run
```

Override `CEPH_CONF` / `CEPH_KEYRING` to mount the credentials elsewhere. The
script exits non-zero with a clear error when either file is missing.
