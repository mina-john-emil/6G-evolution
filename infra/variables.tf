variable "use_spot" {
  type    = bool
  default = false #if use spot instances make true from command: terraform apply -var use_spot=true
}

variable "ran_node_count" {
  type        = number
  default     = 3 # one node per DU (+ its UE); set 0 to switch the RAN nodes off
  description = "Dedicated m7i-flex.large nodes for the OAI DUs and UEs"
}
