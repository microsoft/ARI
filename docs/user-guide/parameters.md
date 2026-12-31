# Parameters Reference

Azure Resource Inventory (ARI) offers a wide range of parameters to customize your inventory report generation. This page provides a comprehensive reference of all available parameters with detailed descriptions and examples.

## Core Parameters

| Parameter | Description | Example |
|-----------|-------------|---------|
| **TenantID** | Specify the tenant ID for inventory | `-TenantID "00000000-0000-0000-0000-000000000000"` |
| **SubscriptionID** | Specify subscription(s) to inventory | `-SubscriptionID "00000000-0000-0000-0000-000000000000"` |
| **ResourceGroup** | Limit inventory to specific resource group(s) | `-ResourceGroup "MyResourceGroup"` |

## Authentication Parameters

| Parameter | Description | Example |
|-----------|-------------|---------|
| **AppId** | Application ID for service principal auth | `-AppId "00000000-0000-0000-0000-000000000000"` |
| **Secret** | Secret for service principal authentication | `-Secret "your-client-secret"` |
| **CertificatePath** | Certificate path for service principal | `-CertificatePath "C:\certificates\cert.pfx"` |
| **DeviceLogin** | Use device login authentication | `-DeviceLogin` |

## Scope Control Parameters

| Parameter | Description | Example |
|-----------|-------------|---------|
| **ManagementGroup** | Match selected subscriptions to the group by ID. ARI stops if none match. | `-ManagementGroup "MyManagementGroup"` |
| **TagKey** | Filter resources by tag key | `-TagKey "Environment"` |
| **TagValue** | Filter resources by tag value | `-TagValue "Production"` |

## Content Options

| Parameter | Description | Example |
|-----------|-------------|---------|
| **SecurityCenter** | Include Security Center data | `-SecurityCenter` |
| **IncludeTags** | Include resource tags (one row per tag; also enables Heavy mode batching, so runs take longer) | `-IncludeTags` |
| **SkipPolicy** | Skip Azure Policy collection | `-SkipPolicy` |
| **SkipVMDetails** | Skip Azure VM Extra Details collection | `-SkipVMDetails` |
| **SkipAdvisory** | Skip Azure Advisory collection | `-SkipAdvisory` |
| **IncludeCosts** | Include Azure Cost details (requires Az.CostManagement) | `-IncludeCosts` |

## Output Options

| Parameter | Description | Example |
|-----------|-------------|---------|
| **ReportName** | Report name prefix. If either output already exists for that minute, both local filenames use the next available suffix (`_2`, `_3`, …). | `-ReportName "MyAzureInventory"` |
| **ReportDir** | Custom directory for report | `-ReportDir "C:\Reports"` |
| **Lite** | Use lightweight Excel generation (no charts) | `-Lite` |

## Diagram Options

| Parameter | Description | Example |
|-----------|-------------|---------|
| **SkipDiagram** | Skip diagram creation | `-SkipDiagram` |
| **DiagramFullEnvironment** | Include all network components in diagram | `-DiagramFullEnvironment` |

## Other Options

| Parameter | Description | Example |
|-----------|-------------|---------|
| **Debug** | Run in debug mode | `-Debug` |
| **NoAutoUpdate** | Skip the auto update of the ARI Module | `-NoAutoUpdate` |
| **AzureEnvironment** | Specify Azure cloud environment | `-AzureEnvironment "AzureUSGovernment"` |
| **Automation** | Run using Automation Account | `-Automation` |
| **StorageAccount** | Storage account for automation output | `-StorageAccount "mystorageaccount"` |
| **StorageContainer** | Storage container for automation output | `-StorageContainer "reports"` |

## Examples of Parameter Combinations

### Basic Inventory with Tags

```powershell
Invoke-ARI -TenantID "00000000-0000-0000-0000-000000000000" -IncludeTags
```

### Scoped Inventory with Security Data

```powershell
Invoke-ARI -SubscriptionID "00000000-0000-0000-0000-000000000000" -SecurityCenter -ReportName "SecureInventory"
```

### Production Environment Inventory

Resource Graph inventory queries apply tag filters alongside the resource group filter. Supply one or more keys or values. When both are supplied, a single tag must match a key and a value, ignoring case. Use `-IncludeTags` to keep all tags on matching resources.

Azure Virtual Desktop session hosts follow the tags of their parent host pool. A matching pool includes its session hosts even when they have no tags. Hosts from other pools are excluded. Other desktop resources must match on their own tags.

```powershell
Invoke-ARI -TagKey "Environment" -TagValue "Production" -ReportDir "C:\Reports\Production"
```

### Management Group Inventory with Service Principal

```powershell
Invoke-ARI -ManagementGroup "MyMgmtGroup" -AppId "00000000-0000-0000-0000-000000000000" -Secret "your-client-secret"
```

### Lightweight Report without Diagrams

```powershell
Invoke-ARI -Lite -SkipDiagram
```

### Full Network Documentation

```powershell
Invoke-ARI -DiagramFullEnvironment
```

### Automation Account Execution

ARI caches completed inventory jobs in batches, including any remaining jobs in the final partial batch.

```powershell
Invoke-ARI -Automation -StorageAccount "mystorageaccount" -StorageContainer "reports"
``` 