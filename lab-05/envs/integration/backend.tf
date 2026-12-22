# State "lab-05-integration": one of three, and the only one this root can touch.
# No address and no credential here: address, lock_address and unlock_address
# come from catshop-state at `terraform init -backend-config=...`, the
# password from TF_HTTP_PASSWORD. A file with an address in it could only
# ever serve one state.
terraform {
  backend "http" {
    lock_method    = "POST"
    unlock_method  = "DELETE"
    retry_wait_min = 5
  }
}
