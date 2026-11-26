#!/bin/bash

# Copyright (c) Microsoft Corporation. All rights reserved.
# Licensed under the MIT License.

# shellcheck disable=SC1090
set -eo pipefail

apimApiVersion="2022-08-01"
restApiName="accessibility-insight-service-scan-api"

# A backend cannot be deleted while policies reference it via <set-backend-service backend-id="...">,
# so remove the referencing operation policies first. The REST API template re-creates both.
deleteBackend() {
    local backendName=$1
    local apimUrl="https://management.azure.com${apimId}"

    local backendNames
    backendNames=$(az rest --method get --url "${apimUrl}/backends?api-version=${apimApiVersion}" --query "value[].name" -o tsv)
    backendNames=${backendNames//$'\r'/}
    if ! grep -qxF "${backendName}" <<<"${backendNames}"; then
        echo "API Management backend ${backendName} not found. Skipping deletion."
        return
    fi

    local operations
    operations=$(az rest --method get --url "${apimUrl}/apis/${restApiName}/operations?api-version=${apimApiVersion}" --query "value[].name" -o tsv 2>/dev/null) || operations=""
    operations=${operations//$'\r'/}
    for operation in ${operations}; do
        local policyUrl="${apimUrl}/apis/${restApiName}/operations/${operation}/policies/policy?api-version=${apimApiVersion}"
        local policy
        policy=$(az rest --method get --url "${policyUrl}" --query "properties.value" -o tsv 2>/dev/null) || policy=""
        if [[ ${policy} == *"backend-id=\"${backendName}\""* ]]; then
            echo "Deleting policy of operation ${operation} referencing backend ${backendName}"
            az rest --method delete --url "${policyUrl}" --headers "If-Match=*" 1>/dev/null
        fi
    done

    echo "Deleting API Management backend ${backendName}"
    az rest --method delete --url "${apimUrl}/backends/${backendName}?api-version=${apimApiVersion}" --headers "If-Match=*" 1>/dev/null
}

deleteRestApiBackends() {
    apimId=$(az apim show --name "$apiManagementName" --resource-group "$resourceGroupName" --query "id" -o tsv)
    deleteBackend "$webApiFuncAppName"
    deleteBackend "$e2eWebApisFuncAppName"
}

deployRestApi() {
    local templateName="$templatesFolder/model-accessibility-insight-service-scan-api-api.template.json"
    echo "Deploying REST API template with resource parameters: Resource = $resourceGroupName, API Instance = $apiManagementName"
    az deployment group create --resource-group "$resourceGroupName" --template-file "$templateName" --parameters functionName="$webApiFuncAppName" e2eFunctionName="$e2eWebApisFuncAppName" apimServiceName="$apiManagementName" 1>/dev/null
    echo "  Completed"
}

restrictWebApiAccess() {
    echo "Restricting function app access to APIM IP address"
    apimIpAddress=$(az apim show --name "$apiManagementName" --resource-group "$resourceGroupName" --query "publicIpAddresses" -o tsv)
    result=$(az functionapp config access-restriction remove -g "$resourceGroupName" \
        -n "$webApiFuncAppName" \
        --rule-name "APIM" \
        --action "Allow" \
        --ip-address "$apimIpAddress") || echo "Error while removing function app network rule"

    result=$(az functionapp config access-restriction add -g "$resourceGroupName" \
        -n "$webApiFuncAppName" \
        --rule-name "APIM" \
        --action "Allow" \
        --ip-address "$apimIpAddress" \
        --priority 100) || echo "Error while adding function app network rule"
}

exitWithUsageInfo() {
    echo "
Usage: ${BASH_SOURCE} -t <Template Location> -r <resource group>
    where 
    Template location - The location for the templates.
    Resource group - The resource group that the REST API needs to be deployed to.
"
    exit 1
}

# Read script arguments
while getopts ":r:t:" option; do
    case $option in
    r) resourceGroupName=${OPTARG} ;;
    t) templatesFolder=${OPTARG} ;;
    *) exitWithUsageInfo ;;
    esac
done

. "${0%/*}/get-resource-names.sh"

if [[ -z $templatesFolder ]] || [[ -z $resourceGroupName ]]; then
    exitWithUsageInfo
fi

. "${0%/*}/process-utilities.sh"

# Delete existing backends so the REST API deployment below re-creates them from the template
deleteRestApiBackends

restApiProcesses=(
    "deployRestApi"
    "restrictWebApiAccess"
)

runCommandsWithoutSecretsInParallel restApiProcesses
