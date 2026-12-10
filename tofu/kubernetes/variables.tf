variable "environment" {
  type = string
}

# Per-root revision selection: "the pin IS the declaration". A pre-merge
# validation of one layer is `tofu apply -var <layer>_branch_name=<PR branch>`
# and nothing else moves. The defaults are what a normal apply converges the
# roots back to, which is also the un-pin path.
variable "base_branch_name" {
  type    = string
  default = "main"
}

variable "core_branch_name" {
  type    = string
  default = "main"
}

variable "apps_branch_name" {
  type    = string
  default = "main"
}
