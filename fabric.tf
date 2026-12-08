# Get the Fabric Capacity so we can use it for workspace assignment.
# The Fabric terraform provider doesn't provide a way to create a capacity, so we do that separately and then make it a dependency by referencing it's output.
data "fabric_capacity" "capacity" {
  # If Capacity already exists replace below with existing name
  display_name = azapi_resource.capacity.name
  lifecycle {
    postcondition {
      condition     = self.state == "Active"
      error_message = "Fabric Capacity is not in Active state. Please check the Fabric Capacity status."
    }
  }
}

# This is used to retrieve the object ids of the users to assign workspace roles to, based on their user principal names (email addresses).
# The Azure AD provider is used for this purpose.
data "azuread_users" "users" {
  user_principal_names = var.workspace_admins
}

# Module workspace is reused to create multiple workspaces for different environments (dev, test, prod).
# The capacity and workspace admins are passed in as variables to the module. The outputs of the module are used to retrieve the resource ids of the created resources.
locals {
  environments = {
    dev = {
      desc       = "Development environment"
      users_role = "Viewer"
    }
    test = {
      desc       = "Testing environment"
      users_role = "Viewer"
    }
    prod = {
      desc       = "Production environment"
      users_role = "Viewer"
    }
    feature = {
      desc       = "Feature workspace for development"
      users_role = "Admin"
    }
  }
}

module "workspace" {
  source   = "./workspace"
  for_each = local.environments # Loop over the environments to create multiple workspaces

  workspace_name = "${var.workspace_name_prefix}-${each.key}"
  description    = each.value.desc

  capacity   = data.fabric_capacity.capacity.id
  users      = data.azuread_users.users.object_ids
  users_role = each.value.users_role
}

output "workspace_identity_sp_ids" {
  description = "Map of environment name to workspace identity service principal id."
  value       = { for env, mod in module.workspace : env => mod.workspace_identity_sp_id }
}

# Fabric Connection for generic CopyJob to be used in pipelines.
# Uses the Workspace Identity credential type, so no client secret is stored in Terraform, GitHub, or Key Vault.
# To validate which values can be used for a connection, use the list-supported-connection-types API
# https://learn.microsoft.com/en-us/rest/api/fabric/core/connections/list-supported-connection-types?tabs=HTTP
resource "fabric_connection" "copyjob" {
  display_name                        = var.connection_name
  connectivity_type                   = "ShareableCloud"
  privacy_level                       = "Organizational"
  allow_usage_in_user_controlled_code = true
  connection_details = {
    creation_method = "CopyJob.Actions"
    type            = "CopyJob"
    parameters      = []
  }
  credential_details = {
    credential_type = "WorkspaceIdentity"
  }

  # Workspace identities must exist before the connection is created.
  depends_on = [module.workspace]
}

# Assign Workspace Admins to the CopyJob connection.
resource "fabric_connection_role_assignment" "copyjob_admins" {
  for_each      = toset(data.azuread_users.users.object_ids)
  connection_id = fabric_connection.copyjob.id
  principal = {
    id   = each.value
    type = "User"
  }
  role = "Owner"
}


resource "fabric_domain" "domain" {
  display_name = var.domain_name
  description  = "Domain for CICD Lab environment"
}

resource "fabric_domain_workspace_assignments" "domain_assignments" {
  domain_id     = fabric_domain.domain.id
  workspace_ids = [for mod in module.workspace : mod.workspace_id]
}

output "workspace_ids" {
  description = "Map of environment name to workspace id."
  value       = { for env, mod in module.workspace : env => mod.workspace_id }
}

output "lakehouse_ids" {
  description = "Map of environment name to lakehouse id."
  value       = { for env, mod in module.workspace : env => mod.lakehouse_id }
}

output "warehouse_ids" {
  description = "Map of environment name to warehouse id."
  value       = { for env, mod in module.workspace : env => mod.warehouse_id }
}

output "copyjob_connection_id" {
  description = "The id of the CopyJob connection."
  value       = fabric_connection.copyjob.id
}

output "metadatadb_ids" {
  description = "Map of environment name to metadata SQL DB id."
  value       = { for env, mod in module.workspace : env => mod.metadatadb_id }
}

output "demodb_ids" {
  description = "Map of environment name to demo SQL DB id."
  value       = { for env, mod in module.workspace : env => mod.demodb_id }
}
