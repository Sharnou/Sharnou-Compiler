# C.1 source-level ownership, control-flow, pipeline and Map/Unmap analysis.
# This evaluator consumes parser-produced AST nodes; it never emits or executes native code.

function New-SharnouC1ComDiagnostic {
    param(
        [Parameter(Mandatory=$true)][ValidateSet('COM-001','COM-002','COM-003','COM-004','COM-005','COM-006','COM-007','COM-008','COM-009','COM-010','COM-011','COM-012')][string]$Code,
        [string]$Interface='',[string]$Method='',[int]$VTableSlot=-1,
        [int]$Line=1,[int]$Column=1,[string]$OwnershipState='unknown',
        [Parameter(Mandatory=$true)][string]$Message
    )
    $category=switch -CaseSensitive ($Code) {
        'COM-001' {'COM_TYPE_IDENTITY'}
        'COM-002' {'COM_METHOD_RESOLUTION'}
        'COM-003' {'COM_METHOD_CONTRACT'}
        'COM-004' {'COM_NULL_OR_FAILED_OUTPUT'}
        'COM-005' {'COM_BORROWED_RELEASE'}
        'COM-006' {'COM_DOUBLE_RELEASE'}
        'COM-007' {'COM_USE_AFTER_RELEASE'}
        'COM-008' {'COM_OWNERSHIP_LEAK'}
        'COM-009' {'COM_PIPELINE_ACCOUNTING'}
        'COM-010' {'COM_MAP_LEASE'}
        'COM-011' {'COM_CONTROL_FLOW_JOIN'}
        'COM-012' {'COM_LEXICAL_LIFETIME'}
        default {'COM_SEMANTICS'}
    }
    return [pscustomobject][ordered]@{
        severity='error'
        category=$category
        code=$Code
        interface=$Interface
        method=$Method
        vtableSlot=$VTableSlot
        sourceLocation=[pscustomobject][ordered]@{line=$Line;column=$Column}
        ownershipState=$OwnershipState
        message=$Message
    }
}
function Throw-SharnouC1ComDiagnostic {
    param(
        [string]$Code,[object]$Node,[string]$Interface='',[string]$Method='',
        [int]$VTableSlot=-1,[string]$OwnershipState='unknown',
        [Parameter(Mandatory=$true)][string]$Message
    )
    $line=1;$column=1
    if($null -ne $Node){if($null -ne $Node.PSObject.Properties['Line']){$line=[int]$Node.Line};if($null -ne $Node.PSObject.Properties['Column']){$column=[int]$Node.Column}}
    $diagnostic=New-SharnouC1ComDiagnostic -Code $Code -Interface $Interface -Method $Method -VTableSlot $VTableSlot -Line $line -Column $column -OwnershipState $OwnershipState -Message $Message
    $diagnosticPath=[string]$script:ComDiagnosticOutputPath
    if(-not [string]::IsNullOrWhiteSpace($diagnosticPath)){
        try{
            $parent=Split-Path -Parent $diagnosticPath
            if(-not [string]::IsNullOrWhiteSpace($parent)){New-Item -ItemType Directory -Path $parent -Force|Out-Null}
            $commit=[string]$env:SHARNOU_EXACT_HEAD_SHA
            if($commit -notmatch '^[a-fA-F0-9]{40}$'){$commit=[string]$env:EXPECTED_SOURCE_SHA}
            $envelope=[pscustomobject][ordered]@{
                schema='sharnou.compiler.tri-0-2c-c1-diagnostics.v1'
                sourceCommit=$commit.ToLowerInvariant()
                semanticGate='PRE_EMISSION_C1'
                diagnostics=@($diagnostic)
            }
            [IO.File]::WriteAllText($diagnosticPath,($envelope|ConvertTo-Json -Depth 24),[Text.UTF8Encoding]::new($false))
        }catch{}
    }
    $exception=[InvalidOperationException]::new($Message)
    $exception.Data['SharnouC1ComDiagnostic']=$diagnostic
    throw $exception
}
function Get-SharnouC1ComSymbolKey {
    param([object]$Node)
    if($null -eq $Node){return ''}
    if([string]$Node.Kind -ceq 'ComOutExpression' -and $null -ne $Node.PSObject.Properties['CellSymbolId']){
        return [string]([int]$Node.CellSymbolId)
    }
    if($null -ne $Node.PSObject.Properties['SymbolId'] -and [int]$Node.SymbolId -gt 0){return [string]([int]$Node.SymbolId)}
    return ''
}
function Get-SharnouC1ComCurrentScopeId {
    param([object]$Call,[int]$FallbackScopeId)
    if($null -ne $Call -and $null -ne $Call.PSObject.Properties['ActiveLexicalScopeIds']){
        $scopes=@($Call.ActiveLexicalScopeIds)
        if($scopes.Count -gt 0){return [int]$scopes[$scopes.Count-1]}
    }
    return $FallbackScopeId
}
function New-SharnouC1ComState {
    param([string]$FunctionId,[int]$RootScopeId,[object[]]$SymbolRecords)
    $ledger=New-SharnouComOwnershipLedger
    $symbols=[Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
    foreach($record in @($SymbolRecords)){
        if([string]$record.function_id -cne $FunctionId){continue}
        $kind=[string]$record.wrapper_kind
        if($kind -notin @('ComRef','ComOut','ComRefArray')){continue}
        $key=[string]([int]$record.symbol_id)
        $state=if($kind -ceq 'ComOut'){'null'}else{'borrowed'}
        Register-SharnouComReference -Ledger $ledger -Symbol $key -Interface ([string]$record.interface) -State $state -Tokens 0 -ScopeId ([int]$record.scope_id)
        $reference=$ledger.References[$key]
        $reference | Add-Member -NotePropertyName WrapperKind -NotePropertyValue $kind -Force
        $reference | Add-Member -NotePropertyName TokenScopes -NotePropertyValue ([Collections.Generic.List[int]]::new()) -Force
        $reference | Add-Member -NotePropertyName EverReleased -NotePropertyValue $false -Force
        $reference | Add-Member -NotePropertyName EverOwned -NotePropertyValue $false -Force
        $symbols.Add($key,$record)
    }
    return [pscustomobject]@{
        FunctionId=$FunctionId
        RootScopeId=$RootScopeId
        Ledger=$ledger
        Symbols=$symbols
        Pending=[Collections.Generic.Dictionary[int,object]]::new()
        CallsVisited=0
        BranchJoins=0
        BranchRefinements=0
        Metrics=[pscustomobject]@{
            CallsVisited=0;BranchJoins=0;BranchRefinements=0
            AddRefEffects=0;ReleaseEffects=0;MapLeaseStarts=0;MapLeaseEnds=0
            PipelineBindingCalls=0;ClearStateCalls=0
            Events=[Collections.Generic.List[object]]::new()
        }
    }
}
function Copy-SharnouC1ComState {
    param([object]$State)
    $ledger=New-SharnouComOwnershipLedger
    foreach($key in $State.Ledger.References.Keys){
        $source=$State.Ledger.References[$key]
        $copy=[pscustomobject]@{
            Symbol=[string]$source.Symbol
            Interface=[string]$source.Interface
            State=[string]$source.State
            Tokens=[int]$source.Tokens
            BorrowedAnchor=[bool]$source.BorrowedAnchor
            PipelineRetains=[int]$source.PipelineRetains
            ScopeId=[int]$source.ScopeId
            WrapperKind=[string]$source.WrapperKind
            TokenScopes=[Collections.Generic.List[int]]::new()
            EverReleased=[bool]$source.EverReleased
            EverOwned=[bool]$source.EverOwned
        }
        foreach($scope in $source.TokenScopes){$copy.TokenScopes.Add([int]$scope)}
        $ledger.References.Add([string]$key,$copy)
    }
    foreach($slot in $State.Ledger.Pipeline.Keys){$ledger.Pipeline.Add([string]$slot,[string]$State.Ledger.Pipeline[$slot])}
    foreach($key in $State.Ledger.MapLeases.Keys){
        $lease=$State.Ledger.MapLeases[$key]
        $ledger.MapLeases.Add([string]$key,[pscustomobject]@{scope_id=[int]$lease.scope_id;active=[bool]$lease.active})
    }
    foreach($event in $State.Ledger.Events){$ledger.Events.Add($event)}
    $pending=[Collections.Generic.Dictionary[int,object]]::new()
    foreach($key in $State.Pending.Keys){$pending.Add([int]$key,$State.Pending[$key])}
    return [pscustomobject]@{
        FunctionId=[string]$State.FunctionId;RootScopeId=[int]$State.RootScopeId
        Ledger=$ledger;Symbols=$State.Symbols;Pending=$pending
        CallsVisited=[int]$State.CallsVisited;BranchJoins=[int]$State.BranchJoins;BranchRefinements=[int]$State.BranchRefinements
        Metrics=$State.Metrics
    }
}
function Get-SharnouC1ComSymbolRecord {
    param([object]$State,[string]$SymbolKey,[object]$Node,[string]$MethodName)
    if(-not $State.Ledger.References.ContainsKey($SymbolKey)){
        Throw-SharnouC1ComDiagnostic -Code 'COM-001' -Node $Node -Method $MethodName -Message "COM symbol '$SymbolKey' has no registered ownership identity in function '$($State.FunctionId)'."
    }
    return $State.Ledger.References[$SymbolKey]
}
function Assert-SharnouC1ComReferenceLive {
    param([object]$State,[string]$SymbolKey,[object]$Node,[string]$MethodName,[bool]$ForRelease=$false)
    $reference=Get-SharnouC1ComSymbolRecord -State $State -SymbolKey $SymbolKey -Node $Node -MethodName $MethodName
    $scope=Get-SharnouC1ComCurrentScopeId -Call $Node -FallbackScopeId $State.RootScopeId
    if(-not (Test-LexicalScopeDescendantOrSame -ScopeId $scope -AncestorScopeId ([int]$reference.ScopeId))){
        Throw-SharnouC1ComDiagnostic -Code 'COM-012' -Node $Node -Interface $reference.Interface -Method $MethodName -OwnershipState $reference.State -Message "Lexical borrow for COM symbol '$SymbolKey' expired at scope $($reference.ScopeId); use occurs in scope $scope."
    }
    if($ForRelease){
        if($reference.TokenScopes.Count -le 0){
            if([string]$reference.State -ceq 'null'){
                Throw-SharnouC1ComDiagnostic -Code 'COM-004' -Node $Node -Interface $reference.Interface -Method $MethodName -VTableSlot ([int]$Node.VTableSlot) -OwnershipState $reference.State -Message "Release on null ComOut<$($reference.Interface)> is invalid."
            }
            if([string]$reference.State -ceq 'consumed_or_released' -or [bool]$reference.EverReleased){
                Throw-SharnouC1ComDiagnostic -Code 'COM-006' -Node $Node -Interface $reference.Interface -Method $MethodName -VTableSlot ([int]$Node.VTableSlot) -OwnershipState $reference.State -Message "Double release on COM symbol '$SymbolKey' with no outstanding caller-owned token."
            }
            if([bool]$reference.BorrowedAnchor){
                Throw-SharnouC1ComDiagnostic -Code 'COM-005' -Node $Node -Interface $reference.Interface -Method $MethodName -VTableSlot ([int]$Node.VTableSlot) -OwnershipState 'borrowed' -Message "Release on borrowed ComRef<$($reference.Interface)> is prohibited without a matching AddRef token."
            }
            Throw-SharnouC1ComDiagnostic -Code 'COM-005' -Node $Node -Interface $reference.Interface -Method $MethodName -VTableSlot ([int]$Node.VTableSlot) -OwnershipState $reference.State -Message "Release on '$SymbolKey' has no caller-owned AddRef/acquisition token; pipeline-retained tokens are not caller-releasable."
        }
    }else{
        if([string]$reference.State -ceq 'null'){
            Throw-SharnouC1ComDiagnostic -Code 'COM-004' -Node $Node -Interface $reference.Interface -Method $MethodName -VTableSlot ([int]$Node.VTableSlot) -OwnershipState 'null' -Message "ComOut<$($reference.Interface)> accessed before a successful HRESULT branch."
        }
        if([string]$reference.State -ceq 'consumed_or_released' -or [int]$reference.Tokens -le 0 -and -not [bool]$reference.BorrowedAnchor -and [int]$reference.PipelineRetains -le 0){
            Throw-SharnouC1ComDiagnostic -Code 'COM-007' -Node $Node -Interface $reference.Interface -Method $MethodName -VTableSlot ([int]$Node.VTableSlot) -OwnershipState $reference.State -Message "Use-after-release on COM symbol '$SymbolKey'."
        }
        if([string]$reference.State -notin @('borrowed','owned')){
            Throw-SharnouC1ComDiagnostic -Code 'COM-004' -Node $Node -Interface $reference.Interface -Method $MethodName -VTableSlot ([int]$Node.VTableSlot) -OwnershipState $reference.State -Message "COM symbol '$SymbolKey' is not live."
        }
    }
    return $reference
}
function Get-SharnouC1ComConstantUInt32 {
    param([object]$Expression,[object]$Call,[string]$Purpose)
    $constant=Get-ConstantValue -Node $Expression
    if(-not $constant.Known -or $constant.Type -cne 'Integer' -or [long]$constant.Value -lt 0 -or [long]$constant.Value -gt [long][UInt32]::MaxValue){
        Throw-SharnouC1ComDiagnostic -Code 'COM-009' -Node $Call -Method ([string]$Call.Name) -VTableSlot ([int]$Call.VTableSlot) -OwnershipState 'unknown' -Message "$Purpose must be a compile-time unsigned 32-bit constant for exact C.1 pipeline/lease accounting."
    }
    return [UInt32]$constant.Value
}
function Get-SharnouC1ComArgumentTargetSymbol {
    param([object]$Argument,[object]$Call,[string]$MethodName)
    $ownershipArgument=$Argument
    if($script:C4RuntimeProbeEnabled -and
       $null -ne $Argument -and
       [string]$Argument.Kind -ceq 'Call' -and
       [string]$Argument.Builtin -ceq 'C4Materializer' -and
       $null -ne $Argument.PSObject.Properties['C4MaterializerId'] -and
       [string]$Argument.C4MaterializerId -ceq 'C4M002') {
        $materializedArguments=@($Argument.Arguments)
        $callFunctionId=[string]$Call.FunctionId
        $targetInterface=[string]$Argument.C4TypeArgument
        if($materializedArguments.Count -ne 1 -or
           [string]::IsNullOrWhiteSpace($callFunctionId) -or
           [string]$Argument.FunctionId -cne $callFunctionId -or
           $targetInterface -notmatch '^[A-Za-z_][A-Za-z0-9_]*$') {
            Throw-SharnouC1ComDiagnostic -Code 'COM-001' -Node $Argument -Method $MethodName -VTableSlot ([int]$Call.VTableSlot) -Message 'C4M002 ownership projection requires one same-function materializer argument and a frozen interface type.'
        }
        $ownershipArgument=$materializedArguments[0]
        if([string]$ownershipArgument.Kind -cne 'Variable' -or
           [string]$ownershipArgument.Type -cne ("ComRef<"+$targetInterface+">") -or
           [int]$ownershipArgument.SymbolId -le 0 -or
           [string]$ownershipArgument.OwnerFunctionId -cne $callFunctionId) {
            Throw-SharnouC1ComDiagnostic -Code 'COM-001' -Node $ownershipArgument -Method $MethodName -VTableSlot ([int]$Call.VTableSlot) -Message 'C4M002 may borrow only a direct same-function ComRef<T> symbol; temporaries, aliases, and cross-function references are prohibited.'
        }
        $activeScopes=@($Argument.ActiveLexicalScopeIds | ForEach-Object { [int]$_ })
        if($activeScopes.Count -lt 1 -or $activeScopes -notcontains [int]$ownershipArgument.OwnerScopeId) {
            Throw-SharnouC1ComDiagnostic -Code 'COM-001' -Node $ownershipArgument -Method $MethodName -VTableSlot ([int]$Call.VTableSlot) -Message 'C4M002 borrowed ComRef<T> must remain inside its owner lexical scope for the complete COM call.'
        }
    }
    $key=Get-SharnouC1ComSymbolKey -Node $ownershipArgument
    if([string]::IsNullOrEmpty($key)) {
        Throw-SharnouC1ComDiagnostic -Code 'COM-001' -Node $Argument -Method $MethodName -VTableSlot ([int]$Call.VTableSlot) -Message "Method '$MethodName' requires a direct compiler-owned COM symbol for ownership tracking."
    }
    return $key
}
function Register-SharnouC1PipelineBinding {
    param([object]$State,[string]$Slot,[object]$Argument,[object]$Call,[string]$MethodName)
    $key=Get-SharnouC1ComArgumentTargetSymbol -Argument $Argument -Call $Call -MethodName $MethodName
    $reference=Assert-SharnouC1ComReferenceLive -State $State -SymbolKey $key -Node $Call -MethodName $MethodName
    if([string]$reference.WrapperKind -cnotin @('ComRef','ComOut','ComRefArray')){
        Throw-SharnouC1ComDiagnostic -Code 'COM-009' -Node $Call -Interface $reference.Interface -Method $MethodName -VTableSlot ([int]$Call.VTableSlot) -OwnershipState $reference.State -Message "Pipeline retention requires a typed ComRef/ComOut/ComRefArray source; '$($reference.WrapperKind)' is not retainable."
    }
    Set-SharnouComPipelineBinding -Ledger $State.Ledger -Slot $Slot -Symbol $key
}
function Invoke-SharnouC1PipelineOwnershipEffect {
    param([object]$State,[object]$Call,[object]$Contract)
    $id=[string]$Contract.contractId;$args=@($Call.Arguments);$method=[string]$Call.Name
    switch -CaseSensitive ($id) {
        'ID3D11DeviceContext.IASetInputLayout' {
            Register-SharnouC1PipelineBinding -State $State -Slot 'IA.InputLayout' -Argument $args[0] -Call $Call -MethodName $method
        }
        'ID3D11DeviceContext.VSSetShader' {
            Register-SharnouC1PipelineBinding -State $State -Slot 'VS.Shader' -Argument $args[0] -Call $Call -MethodName $method
        }
        'ID3D11DeviceContext.PSSetShader' {
            Register-SharnouC1PipelineBinding -State $State -Slot 'PS.Shader' -Argument $args[0] -Call $Call -MethodName $method
        }
        'ID3D11DeviceContext.IASetIndexBuffer' {
            Register-SharnouC1PipelineBinding -State $State -Slot 'IA.IndexBuffer' -Argument $args[0] -Call $Call -MethodName $method
        }
        {$_ -in @('ID3D11DeviceContext.IASetVertexBuffers','ID3D11DeviceContext.VSSetConstantBuffers')} {
            $start=Get-SharnouC1ComConstantUInt32 -Expression $args[0] -Call $Call -Purpose 'Pipeline StartSlot'
            $count=Get-SharnouC1ComConstantUInt32 -Expression $args[1] -Call $Call -Purpose 'Pipeline NumBuffers'
            if($count -gt 32 -or ([UInt64]$start+[UInt64]$count) -gt 256){
                Throw-SharnouC1ComDiagnostic -Code 'COM-009' -Node $Call -Method $method -VTableSlot ([int]$Call.VTableSlot) -OwnershipState 'out_of_range' -Message "Pipeline buffer range start=$start count=$count exceeds the bounded C.1 range."
            }
            $prefix=if($id -ceq 'ID3D11DeviceContext.IASetVertexBuffers'){'IA.VertexBuffer'}else{'VS.ConstantBuffer'}
            for($i=[UInt32]0;$i -lt $count;$i++){
                Register-SharnouC1PipelineBinding -State $State -Slot ("$prefix[{0}]" -f ([UInt32]($start+$i))) -Argument $args[2] -Call $Call -MethodName $method
            }
        }
        'ID3D11DeviceContext.OMSetRenderTargets' {
            $count=Get-SharnouC1ComConstantUInt32 -Expression $args[0] -Call $Call -Purpose 'OM NumViews'
            if($count -gt 8){Throw-SharnouC1ComDiagnostic -Code 'COM-009' -Node $Call -Method $method -VTableSlot ([int]$Call.VTableSlot) -OwnershipState 'out_of_range' -Message "OM render-target count $count exceeds the D3D11 eight-target bound."}
            for($i=[UInt32]0;$i -lt $count;$i++){
                Register-SharnouC1PipelineBinding -State $State -Slot ("OM.RenderTarget[{0}]" -f $i) -Argument $args[1] -Call $Call -MethodName $method
            }
        }
        default {
            Throw-SharnouC1ComDiagnostic -Code 'COM-009' -Node $Call -Method $method -VTableSlot ([int]$Call.VTableSlot) -OwnershipState 'unsupported_binding' -Message "No C.1 pipeline retention rule is registered for '$id'."
        }
    }
}
function Invoke-SharnouC1ComMethodCall {
    param([object]$State,[object]$Call,[bool]$CaptureHResult=$false)
    $State.Metrics.CallsVisited=[int]$State.Metrics.CallsVisited+1
    $State.Metrics.Events.Add([pscustomobject][ordered]@{
        operation='ComMethodCall';contract_id=[string]$Call.ContractId;interface=[string]$Call.ReceiverInterface
        method=[string]$Call.Name;vtable_slot=[int]$Call.VTableSlot;line=[int]$Call.Line;column=[int]$Call.Column
    })
    $contractId=[string]$Call.ContractId
    if(-not $script:ComMethodMap.ContainsKey($contractId)){
        Throw-SharnouC1ComDiagnostic -Code 'COM-003' -Node $Call -Interface ([string]$Call.ReceiverInterface) -Method ([string]$Call.Name) -VTableSlot ([int]$Call.VTableSlot) -Message "ComMethodCall '$contractId' is absent from the frozen manifest."
    }
    $contract=$script:ComMethodMap[$contractId]
    $needsHResultRefinement=(@($contract.ownershipEffects) -contains 'acquires_typed_out_ref_on_success' -or @($contract.ownershipEffects) -contains 'creates_mapping_lease_on_success')
    if($needsHResultRefinement -and -not $CaptureHResult){
        Throw-SharnouC1ComDiagnostic -Code 'COM-003' -Node $Call -Interface ([string]$Call.ReceiverInterface) -Method ([string]$Call.Name) -VTableSlot ([int]$Call.VTableSlot) -Message "Ownership-producing HRESULT call '$contractId' must be assigned to an HRESULT variable and refined by a success/failure control-flow branch."
    }
    if([int]$Call.VTableSlot -ne [int]$contract.slot){
        Throw-SharnouC1ComDiagnostic -Code 'COM-003' -Node $Call -Interface ([string]$Call.ReceiverInterface) -Method ([string]$Call.Name) -VTableSlot ([int]$Call.VTableSlot) -Message "AST vtable slot $($Call.VTableSlot) does not match manifest slot $($contract.slot) for '$contractId'."
    }
    $receiverKey=Get-SharnouC1ComSymbolKey -Node $Call.Left
    $receiver=Assert-SharnouC1ComReferenceLive -State $State -SymbolKey $receiverKey -Node $Call -MethodName ([string]$Call.Name) -ForRelease:([string]$Call.ContractId -ceq 'IUnknown.Release')
    $parameters=@($contract.parameters);$arguments=@($Call.Arguments)
    if($parameters.Count -ne $arguments.Count){
        Throw-SharnouC1ComDiagnostic -Code 'COM-003' -Node $Call -Interface $receiver.Interface -Method ([string]$Call.Name) -VTableSlot ([int]$Call.VTableSlot) -OwnershipState $receiver.State -Message "AST argument count does not match frozen contract '$contractId'."
    }
    for($i=0;$i -lt $parameters.Count;$i++){
        if([string]$parameters[$i].shape -ceq 'typed_com_ref' -or [string]$parameters[$i].shape -ceq 'bounded_com_ref_array'){
            $key=Get-SharnouC1ComArgumentTargetSymbol -Argument $arguments[$i] -Call $Call -MethodName ([string]$Call.Name)
            $null=Assert-SharnouC1ComReferenceLive -State $State -SymbolKey $key -Node $Call -MethodName ([string]$Call.Name)
        }
    }
    $scope=Get-SharnouC1ComCurrentScopeId -Call $Call -FallbackScopeId $State.RootScopeId
    $contractId=[string]$contract.contractId
    if($contractId -ceq 'IUnknown.AddRef'){
        $null=Add-SharnouComReferenceToken -Ledger $State.Ledger -Symbol $receiverKey
        $receiver.TokenScopes.Add([int]$scope);$receiver.EverOwned=$true
        $State.Metrics.AddRefEffects=[int]$State.Metrics.AddRefEffects+1
        $State.Metrics.Events.Add([pscustomobject]@{operation='AddRef';symbol=$receiverKey;line=[int]$Call.Line;column=[int]$Call.Column})
        return $null
    }
    if($contractId -ceq 'IUnknown.Release'){
        if($receiver.TokenScopes.Count -le 0){
            Assert-SharnouC1ComReferenceLive -State $State -SymbolKey $receiverKey -Node $Call -MethodName 'Release' -ForRelease
        }
        if($receiver.Tokens -le 0){
            Throw-SharnouC1ComDiagnostic -Code 'COM-005' -Node $Call -Interface $receiver.Interface -Method 'Release' -VTableSlot ([int]$Call.VTableSlot) -OwnershipState $receiver.State -Message 'Release has no matching caller-owned AddRef/acquisition token.'
        }
        $null=Release-SharnouComReferenceToken -Ledger $State.Ledger -Symbol $receiverKey
        $receiver.TokenScopes.RemoveAt($receiver.TokenScopes.Count-1)
        $State.Metrics.ReleaseEffects=[int]$State.Metrics.ReleaseEffects+1
        $State.Metrics.Events.Add([pscustomobject]@{operation='Release';symbol=$receiverKey;line=[int]$Call.Line;column=[int]$Call.Column})
        if($receiver.Tokens -eq 0 -and -not $receiver.BorrowedAnchor){$receiver.EverReleased=$true}
        return $null
    }
    if($contractId -ceq 'ID3D11DeviceContext.ClearState'){
        try{Clear-SharnouComPipelineBindings -Ledger $State.Ledger}
        catch{Throw-SharnouC1ComDiagnostic -Code 'COM-009' -Node $Call -Interface $receiver.Interface -Method 'ClearState' -VTableSlot ([int]$Call.VTableSlot) -OwnershipState 'pipeline_inconsistent' -Message $_.Exception.Message}
        $State.Metrics.ClearStateCalls=[int]$State.Metrics.ClearStateCalls+1
        $State.Metrics.Events.Add([pscustomobject]@{operation='ClearState';line=[int]$Call.Line;column=[int]$Call.Column})
        return $null
    }
    if($contractId -ceq 'ID3D11DeviceContext.Unmap'){
        $resourceKey=Get-SharnouC1ComArgumentTargetSymbol -Argument $arguments[0] -Call $Call -MethodName 'Unmap'
        $subresource=Get-SharnouC1ComConstantUInt32 -Expression $arguments[1] -Call $Call -Purpose 'Unmap Subresource'
        $leaseKey="$resourceKey|$subresource"
        if(-not $State.Ledger.MapLeases.ContainsKey($leaseKey)){
            Throw-SharnouC1ComDiagnostic -Code 'COM-010' -Node $Call -Interface $receiver.Interface -Method 'Unmap' -VTableSlot ([int]$Call.VTableSlot) -OwnershipState 'no_active_lease' -Message "Unmatched, failed-branch, or duplicate Unmap for (resource symbol $resourceKey, subresource $subresource)."
        }
        $lease=$State.Ledger.MapLeases[$leaseKey]
        if(-not (Test-LexicalScopeDescendantOrSame -ScopeId $scope -AncestorScopeId ([int]$lease.scope_id))){
            Throw-SharnouC1ComDiagnostic -Code 'COM-010' -Node $Call -Interface $receiver.Interface -Method 'Unmap' -VTableSlot ([int]$Call.VTableSlot) -OwnershipState 'expired_lease' -Message "Unmap escaped the lexical Map lease scope $($lease.scope_id)."
        }
        try{End-SharnouComMapLease -Ledger $State.Ledger -ResourceSymbol $resourceKey -Subresource $subresource -ScopeId ([int]$lease.scope_id)}
        catch{Throw-SharnouC1ComDiagnostic -Code 'COM-010' -Node $Call -Interface $receiver.Interface -Method 'Unmap' -VTableSlot ([int]$Call.VTableSlot) -OwnershipState 'lease_mismatch' -Message $_.Exception.Message}
        $State.Metrics.MapLeaseEnds=[int]$State.Metrics.MapLeaseEnds+1
        $State.Metrics.Events.Add([pscustomobject]@{operation='Unmap';resource_symbol=$resourceKey;subresource=[UInt32]$subresource;line=[int]$Call.Line;column=[int]$Call.Column})
        return $null
    }
    $pipelineEffect=@($contract.ownershipEffects | Where-Object {[string]$_ -like 'retains_pipeline_ref:*'})
    if($pipelineEffect.Count -gt 0){
        Invoke-SharnouC1PipelineOwnershipEffect -State $State -Call $Call -Contract $contract
        $State.Metrics.PipelineBindingCalls=[int]$State.Metrics.PipelineBindingCalls+1
        $State.Metrics.Events.Add([pscustomobject]@{operation='PipelineBinding';contract_id=$contractId;line=[int]$Call.Line;column=[int]$Call.Column})
        return $null
    }
    if($CaptureHResult -and [string]$contract.return.type -ceq 'HRESULT'){
        if(@($contract.ownershipEffects) -contains 'acquires_typed_out_ref_on_success'){
            $outputs=[Collections.Generic.List[object]]::new()
            for($i=0;$i -lt $parameters.Count;$i++){
                if([string]$parameters[$i].shape -cne 'typed_com_out_cell'){continue}
                $key=Get-SharnouC1ComArgumentTargetSymbol -Argument $arguments[$i] -Call $Call -MethodName ([string]$Call.Name)
                $outRef=Get-SharnouC1ComSymbolRecord -State $State -SymbolKey $key -Node $Call -MethodName ([string]$Call.Name)
                if([string]$outRef.WrapperKind -cne 'ComOut' -or [string]$outRef.State -cne 'null'){
                    Throw-SharnouC1ComDiagnostic -Code 'COM-004' -Node $Call -Interface $outRef.Interface -Method ([string]$Call.Name) -VTableSlot ([int]$Call.VTableSlot) -OwnershipState $outRef.State -Message "Output cell for '$contractId' must be a null-initialized ComOut<$($outRef.Interface)> before the call."
                }
                $outputs.Add([pscustomobject]@{symbol=$key;interface=[string]$outRef.Interface})
            }
            if($outputs.Count -gt 0){return [pscustomobject]@{Kind='ComOut';Call=$Call;Outputs=$outputs.ToArray()}}
        }
        if(@($contract.ownershipEffects) -contains 'creates_mapping_lease_on_success'){
            $resourceKey=Get-SharnouC1ComArgumentTargetSymbol -Argument $arguments[0] -Call $Call -MethodName 'Map'
            $subresource=Get-SharnouC1ComConstantUInt32 -Expression $arguments[1] -Call $Call -Purpose 'Map Subresource'
            return [pscustomobject]@{Kind='Map';Call=$Call;ResourceSymbol=$resourceKey;Subresource=$subresource}
        }
    }
    return $null
}
function Complete-SharnouC1ComPendingResult {
    param([object]$State,[object]$Pending,[bool]$Succeeded,[int]$SuccessScopeId,[object]$IfNode)
    if([string]$Pending.Kind -ceq 'ComOut'){
        foreach($output in @($Pending.Outputs)){
            try{
                $reference=Complete-SharnouComOut -Ledger $State.Ledger -Symbol ([string]$output.symbol) -HResultSucceeded $Succeeded -OutputWasInitiallyNull $true -OutputIsNull (-not $Succeeded) -ExpectedInterface ([string]$output.interface)
                if($Succeeded){
                    $reference.TokenScopes.Add([int]$SuccessScopeId);$reference.EverOwned=$true
                }
            }catch{
                $ref=$State.Ledger.References[[string]$output.symbol]
                Throw-SharnouC1ComDiagnostic -Code 'COM-004' -Node $Pending.Call -Interface $ref.Interface -Method ([string]$Pending.Call.Name) -VTableSlot ([int]$Pending.Call.VTableSlot) -OwnershipState $ref.State -Message $_.Exception.Message
            }
        }
        return
    }
    if([string]$Pending.Kind -ceq 'Map' -and $Succeeded){
        try{
            $null=Start-SharnouComMapLease -Ledger $State.Ledger -ResourceSymbol ([string]$Pending.ResourceSymbol) -Subresource ([UInt32]$Pending.Subresource) -HResultSucceeded $true -ScopeId $SuccessScopeId
            $State.Metrics.MapLeaseStarts=[int]$State.Metrics.MapLeaseStarts+1
            $State.Metrics.Events.Add([pscustomobject]@{operation='Map';resource_symbol=[string]$Pending.ResourceSymbol;subresource=[UInt32]$Pending.Subresource;line=[int]$Pending.Call.Line;column=[int]$Pending.Call.Column})
        }catch{
            Throw-SharnouC1ComDiagnostic -Code 'COM-010' -Node $Pending.Call -Interface ([string]$Pending.Call.ReceiverInterface) -Method 'Map' -VTableSlot ([int]$Pending.Call.VTableSlot) -OwnershipState 'duplicate_or_invalid_lease' -Message $_.Exception.Message
        }
    }
}
function Get-SharnouC1HResultBranchFact {
    param([object]$Condition)
    if([string]$Condition.Kind -cne 'Comparison'){return $null}
    $op=[string]$Condition.Operator
    if($op -notin @('>=','<')){return $null}
    $left=$Condition.Left;$right=$Condition.Right
    if([string]$left.Kind -ceq 'Variable'){
        $constant=Get-ConstantValue -Node $right
        if($constant.Known -and [long]$constant.Value -eq 0){
            return [pscustomobject]@{SymbolId=[int]$left.SymbolId;TrueOutcome=$(if($op -ceq '>='){'success'}else{'failure'})}
        }
    }
    if([string]$right.Kind -ceq 'Variable'){
        $constant=Get-ConstantValue -Node $left
        if($constant.Known -and [long]$constant.Value -eq 0){
            # 0 <= hr is equivalent to hr >= 0; the supported '<' form is not symmetric here.
            if($op -ceq '<'){return [pscustomobject]@{SymbolId=[int]$right.SymbolId;TrueOutcome='failure'}}
        }
    }
    return $null
}
function Assert-SharnouC1ComScopeExit {
    param([object]$State,[int]$ScopeId,[object]$Node,[bool]$FunctionExit=$false)
    foreach($reference in $State.Ledger.References.Values){
        foreach($tokenScope in @($reference.TokenScopes.ToArray())){
            if($FunctionExit -or (Test-LexicalScopeDescendantOrSame -ScopeId ([int]$tokenScope) -AncestorScopeId $ScopeId)){
                Throw-SharnouC1ComDiagnostic -Code 'COM-008' -Node $Node -Interface $reference.Interface -Method '' -OwnershipState ("owned;tokens={0}" -f $reference.Tokens) -Message "Owned COM token leaked at lexical scope exit: symbol '$($reference.Symbol)', acquisition scope $tokenScope, outstanding owned tokens $($reference.TokenScopes.Count)."
            }
        }
    }
    foreach($key in @($State.Ledger.MapLeases.Keys)){
        $lease=$State.Ledger.MapLeases[$key]
        if($FunctionExit -or (Test-LexicalScopeDescendantOrSame -ScopeId ([int]$lease.scope_id) -AncestorScopeId $ScopeId)){
            Throw-SharnouC1ComDiagnostic -Code 'COM-010' -Node $Node -Method 'Map' -OwnershipState 'lease_active' -Message "Unclosed Map lease on (resource, subresource): '$key' at lexical scope exit."
        }
    }
}
function Join-SharnouC1ComStates {
    param([object]$ThenState,[object]$ElseState,[object]$IfNode)
    $leftKeys=@($ThenState.Ledger.References.Keys | Sort-Object -CaseSensitive)
    $rightKeys=@($ElseState.Ledger.References.Keys | Sort-Object -CaseSensitive)
    if(($leftKeys -join '|') -cne ($rightKeys -join '|')){
        Throw-SharnouC1ComDiagnostic -Code 'COM-011' -Node $IfNode -OwnershipState 'symbol_set_mismatch' -Message 'COM ownership symbol sets differ across control-flow branches.'
    }
    foreach($key in $leftKeys){
        $a=$ThenState.Ledger.References[$key];$b=$ElseState.Ledger.References[$key]
        $same=($a.Interface -ceq $b.Interface -and $a.Tokens -eq $b.Tokens -and $a.BorrowedAnchor -eq $b.BorrowedAnchor -and $a.PipelineRetains -eq $b.PipelineRetains -and (@($a.TokenScopes.ToArray()) -join ',') -ceq (@($b.TokenScopes.ToArray()) -join ','))
        if(-not $same){
            Throw-SharnouC1ComDiagnostic -Code 'COM-011' -Node $IfNode -Interface $a.Interface -OwnershipState ("then={0}/{1};else={2}/{3}" -f $a.State,$a.Tokens,$b.State,$b.Tokens) -Message "COM ownership state differs across if/else join for symbol '$key'."
        }
        $a.EverReleased=([bool]$a.EverReleased -or [bool]$b.EverReleased)
        $a.EverOwned=([bool]$a.EverOwned -or [bool]$b.EverOwned)
        if([int]$a.Tokens -eq 0 -and -not [bool]$a.BorrowedAnchor -and [int]$a.PipelineRetains -eq 0){
            if($a.State -ceq 'consumed_or_released' -or $b.State -ceq 'consumed_or_released'){$a.State='consumed_or_released'}else{$a.State='null'}
        }
    }
    if($ThenState.Ledger.Pipeline.Count -ne $ElseState.Ledger.Pipeline.Count){
        Throw-SharnouC1ComDiagnostic -Code 'COM-011' -Node $IfNode -OwnershipState 'pipeline_slot_mismatch' -Message 'Pipeline bindings differ at the if/else ownership join.'
    }
    foreach($slot in $ThenState.Ledger.Pipeline.Keys){
        if(-not $ElseState.Ledger.Pipeline.ContainsKey($slot) -or $ThenState.Ledger.Pipeline[$slot] -cne $ElseState.Ledger.Pipeline[$slot]){
            Throw-SharnouC1ComDiagnostic -Code 'COM-011' -Node $IfNode -OwnershipState 'pipeline_binding_mismatch' -Message "Pipeline binding differs at slot '$slot' across control-flow branches."
        }
    }
    if($ThenState.Ledger.MapLeases.Count -ne $ElseState.Ledger.MapLeases.Count){
        Throw-SharnouC1ComDiagnostic -Code 'COM-011' -Node $IfNode -OwnershipState 'map_lease_mismatch' -Message 'Map lease sets differ at the if/else ownership join.'
    }
    foreach($key in $ThenState.Ledger.MapLeases.Keys){
        if(-not $ElseState.Ledger.MapLeases.ContainsKey($key) -or [int]$ThenState.Ledger.MapLeases[$key].scope_id -ne [int]$ElseState.Ledger.MapLeases[$key].scope_id){
            Throw-SharnouC1ComDiagnostic -Code 'COM-011' -Node $IfNode -OwnershipState 'map_lease_mismatch' -Message "Map lease '$key' differs across control-flow branches."
        }
    }
    if(($ThenState.Pending.Keys | Sort-Object) -join '|' -cne (($ElseState.Pending.Keys | Sort-Object) -join '|')){
        Throw-SharnouC1ComDiagnostic -Code 'COM-011' -Node $IfNode -OwnershipState 'pending_hresult_mismatch' -Message 'Pending HRESULT ownership effects differ across control-flow branches.'
    }
    $ThenState.BranchJoins=[int]$ThenState.BranchJoins+1
    $ThenState.Metrics.BranchJoins=[int]$ThenState.Metrics.BranchJoins+1
    return $ThenState
}
function Invoke-SharnouC1ComExpression {
    param([object]$State,[object]$Expression,[bool]$CaptureHResult=$false)
    if($null -eq $Expression){return $null}
    if([string]$Expression.Kind -ceq 'ComMethodCall'){
        return (Invoke-SharnouC1ComMethodCall -State $State -Call $Expression -CaptureHResult $CaptureHResult)
    }
    if($null -ne $Expression.PSObject.Properties['Left']){$null=Invoke-SharnouC1ComExpression -State $State -Expression $Expression.Left}
    if($null -ne $Expression.PSObject.Properties['Right']){$null=Invoke-SharnouC1ComExpression -State $State -Expression $Expression.Right}
    if($null -ne $Expression.PSObject.Properties['Operand']){$null=Invoke-SharnouC1ComExpression -State $State -Expression $Expression.Operand}
    foreach($argument in @($Expression.Arguments)){$null=Invoke-SharnouC1ComExpression -State $State -Expression $argument}
    return $null
}
function Invoke-SharnouC1ComStatements {
    param([object]$State,[object[]]$Statements,[int]$ScopeId)
    foreach($statement in @($Statements)){
        switch -CaseSensitive ([string]$statement.Kind){
            'Let' {
                if([string]$statement.Expression.Kind -ceq 'ComMethodCall'){
                    $pending=Invoke-SharnouC1ComMethodCall -State $State -Call $statement.Expression -CaptureHResult ([string]$statement.Expression.Type -ceq 'Integer')
                    if($null -ne $pending){$State.Pending[[int]$statement.SymbolId]=$pending}
                }else{$null=Invoke-SharnouC1ComExpression -State $State -Expression $statement.Expression}
            }
            'Assign' {
                if($null -ne $statement.Expression -and [string]$statement.Expression.Kind -ceq 'ComMethodCall'){
                    $pending=Invoke-SharnouC1ComMethodCall -State $State -Call $statement.Expression -CaptureHResult ([string]$statement.Expression.Type -ceq 'Integer')
                    if($null -ne $pending){$State.Pending[[int]$statement.SymbolId]=$pending}
                }else{$null=Invoke-SharnouC1ComExpression -State $State -Expression $statement.Expression}
            }
            'ComCallStatement' {$null=Invoke-SharnouC1ComMethodCall -State $State -Call $statement.Expression -CaptureHResult $false}
            'Return' {$null=Invoke-SharnouC1ComExpression -State $State -Expression $statement.Expression}
            'Print' {$null=Invoke-SharnouC1ComExpression -State $State -Expression $statement.Expression}
            'NativeStructFieldStore' {$null=Invoke-SharnouC1ComExpression -State $State -Expression $statement.Expression}
            'Block' {
                $State=Invoke-SharnouC1ComStatements -State $State -Statements @($statement.Statements) -ScopeId ([int]$statement.ScopeId)
                Assert-SharnouC1ComScopeExit -State $State -ScopeId ([int]$statement.ScopeId) -Node $statement
            }
            'If' {
                $thenState=Copy-SharnouC1ComState -State $State
                $elseState=Copy-SharnouC1ComState -State $State
                $fact=Get-SharnouC1HResultBranchFact -Condition $statement.Expression
                if($null -ne $fact -and $State.Pending.ContainsKey([int]$fact.SymbolId)){
                    $pending=$State.Pending[[int]$fact.SymbolId]
                    $thenSucceeded=([string]$fact.TrueOutcome -ceq 'success')
                    $parentScope=if($null -ne $statement.PSObject.Properties['ParentScopeId']){[int]$statement.ParentScopeId}else{$ScopeId}
                    $thenOutcome=if($thenSucceeded){$true}else{$false}
                    $elseOutcome=-not $thenOutcome
                    $thenSuccessScope=if($thenSucceeded -and [int]$statement.ThenScopeId -gt 0){[int]$statement.ThenScopeId}else{if(-not $thenSucceeded -and [int]$statement.ElseScopeId -gt 0){[int]$statement.ElseScopeId}else{$parentScope}}
                    $elseSuccessScope=if(-not $thenSucceeded -and [int]$statement.ElseScopeId -gt 0){[int]$statement.ElseScopeId}else{if($thenSucceeded -and [int]$statement.ThenScopeId -gt 0){[int]$statement.ThenScopeId}else{$parentScope}}
                    if($thenSucceeded){Complete-SharnouC1ComPendingResult -State $thenState -Pending $pending -Succeeded $true -SuccessScopeId $thenSuccessScope -IfNode $statement}
                    else{Complete-SharnouC1ComPendingResult -State $thenState -Pending $pending -Succeeded $false -SuccessScopeId $thenSuccessScope -IfNode $statement}
                    if(-not $thenSucceeded){Complete-SharnouC1ComPendingResult -State $elseState -Pending $pending -Succeeded $true -SuccessScopeId $elseSuccessScope -IfNode $statement}
                    else{Complete-SharnouC1ComPendingResult -State $elseState -Pending $pending -Succeeded $false -SuccessScopeId $elseSuccessScope -IfNode $statement}
                    $null=$thenState.Pending.Remove([int]$fact.SymbolId)
                    $null=$elseState.Pending.Remove([int]$fact.SymbolId)
                    $State.Metrics.BranchRefinements=[int]$State.Metrics.BranchRefinements+1
                }
                $thenState=Invoke-SharnouC1ComStatements -State $thenState -Statements @($statement.Statements) -ScopeId ([int]$statement.ThenScopeId)
                if([int]$statement.ThenScopeId -gt 0){Assert-SharnouC1ComScopeExit -State $thenState -ScopeId ([int]$statement.ThenScopeId) -Node $statement}
                if([int]$statement.ElseScopeId -gt 0){
                    $elseState=Invoke-SharnouC1ComStatements -State $elseState -Statements @($statement.ElseStatements) -ScopeId ([int]$statement.ElseScopeId)
                    Assert-SharnouC1ComScopeExit -State $elseState -ScopeId ([int]$statement.ElseScopeId) -Node $statement
                }else{
                    $elseState=Invoke-SharnouC1ComStatements -State $elseState -Statements @($statement.ElseStatements) -ScopeId $ScopeId
                }
                $State=Join-SharnouC1ComStates -ThenState $thenState -ElseState $elseState -IfNode $statement
                $State.BranchRefinements=[int]$State.BranchRefinements
            }
            'While' {
                $before=Copy-SharnouC1ComState -State $State
                $loop=Copy-SharnouC1ComState -State $State
                $loop=Invoke-SharnouC1ComStatements -State $loop -Statements @($statement.Statements) -ScopeId ([int]$statement.BodyScopeId)
                Assert-SharnouC1ComScopeExit -State $loop -ScopeId ([int]$statement.BodyScopeId) -Node $statement
                $State=Join-SharnouC1ComStates -ThenState $before -ElseState $loop -IfNode $statement
            }
            default {
                if($null -ne $statement.Expression){$null=Invoke-SharnouC1ComExpression -State $State -Expression $statement.Expression}
            }
        }
    }
    return $State
}
function Invoke-SharnouC1ComOwnershipAnalysis {
    param(
        [Parameter(Mandatory=$true)][AllowEmptyCollection()][object[]]$FunctionRecords,
        [Parameter(Mandatory=$true)][AllowEmptyCollection()][object[]]$SymbolRecords,
        [Parameter(Mandatory=$true)][object]$MainContext,
        [Parameter(Mandatory=$true)][AllowEmptyCollection()][object[]]$MainStatements
    )
    $reports=[Collections.Generic.List[object]]::new()
    $allCalls=0;$allJoins=0;$allRefinements=0;$allBindings=0;$allMapStarts=0;$allUnmaps=0;$allReleaseEffects=0;$allAddRefEffects=0
    $contexts=[Collections.Generic.List[object]]::new()
    foreach($function in @($FunctionRecords)){
        if($null -ne $function.Context){
            $contexts.Add([pscustomobject]@{FunctionId=[string]$function.Context.FunctionId;RootScopeId=[int]$function.Context.RootScopeId;Statements=@($function.Context.Statements.ToArray());ReturnExpression=$function.ReturnExpression;Name=[string]$function.Name})
        }
    }
    if($null -ne $MainContext){
        $contexts.Add([pscustomobject]@{FunctionId=[string]$MainContext.FunctionId;RootScopeId=[int]$MainContext.RootScopeId;Statements=@($MainStatements);ReturnExpression=$null;Name='__entry'})
    }
    foreach($context in $contexts){
        $state=New-SharnouC1ComState -FunctionId $context.FunctionId -RootScopeId $context.RootScopeId -SymbolRecords $SymbolRecords
        $state=Invoke-SharnouC1ComStatements -State $state -Statements @($context.Statements) -ScopeId $context.RootScopeId
        if($null -ne $context.ReturnExpression){$null=Invoke-SharnouC1ComExpression -State $state -Expression $context.ReturnExpression}
        foreach($pendingKey in @($state.Pending.Keys)){
            $pending=$state.Pending[[int]$pendingKey]
            if([string]$pending.Kind -ceq 'ComOut'){
                Throw-SharnouC1ComDiagnostic -Code 'COM-008' -Node $pending.Call -Interface ([string]$pending.Call.ReceiverInterface) -Method ([string]$pending.Call.Name) -VTableSlot ([int]$pending.Call.VTableSlot) -OwnershipState 'unrefined_hresult_output' -Message "HRESULT from '$($pending.Call.ContractId)' was not success/failure-refined; the COM output may contain an untracked owned reference."
            }
            if([string]$pending.Kind -ceq 'Map'){
                Throw-SharnouC1ComDiagnostic -Code 'COM-010' -Node $pending.Call -Interface ([string]$pending.Call.ReceiverInterface) -Method 'Map' -VTableSlot ([int]$pending.Call.VTableSlot) -OwnershipState 'unrefined_hresult_map' -Message 'Map HRESULT was not success/failure-refined; mapping lease ownership cannot be determined.'
            }
        }
        Assert-SharnouC1ComScopeExit -State $state -ScopeId $context.RootScopeId -Node $context -FunctionExit $true
        foreach($reference in $state.Ledger.References.Values){
            if([int]$reference.Tokens -gt [int]$reference.PipelineRetains){
                Throw-SharnouC1ComDiagnostic -Code 'COM-008' -Node $context -Interface $reference.Interface -OwnershipState ("tokens={0};pipeline={1}" -f $reference.Tokens,$reference.PipelineRetains) -Message "Function '$($context.Name)' exits with outstanding COM ownership on symbol '$($reference.Symbol)'."
            }
        }
        if($state.Ledger.Pipeline.Count -gt 0){
            $slots=@($state.Ledger.Pipeline.Keys)
            Throw-SharnouC1ComDiagnostic -Code 'COM-009' -Node $context -OwnershipState 'pipeline_retained' -Message "Function '$($context.Name)' exits with retained pipeline bindings: $($slots -join ', '). ClearState or replace every retained slot before exit."
        }
        if($state.Ledger.MapLeases.Count -gt 0){
            Throw-SharnouC1ComDiagnostic -Code 'COM-010' -Node $context -OwnershipState 'lease_active' -Message "Function '$($context.Name)' exits with open Map leases: $(@($state.Ledger.MapLeases.Keys) -join ', ')."
        }
        $null=Assert-SharnouComOwnershipBalanced -Ledger $state.Ledger
        $allCalls += [int]$state.Metrics.CallsVisited
        $allJoins += [int]$state.Metrics.BranchJoins
        $allRefinements += [int]$state.Metrics.BranchRefinements
        $allBindings += [int]$state.Metrics.Events.Count
        $allMapStarts += [int]$state.Metrics.MapLeaseStarts
        $allUnmaps += [int]$state.Metrics.MapLeaseEnds
        $allReleaseEffects += [int]$state.Metrics.ReleaseEffects
        $allAddRefEffects += [int]$state.Metrics.AddRefEffects
        $reports.Add([pscustomobject][ordered]@{
            function=$context.Name;function_id=$context.FunctionId;com_references=$state.Ledger.References.Count
            calls_visited=$state.Metrics.CallsVisited;branch_joins=$state.Metrics.BranchJoins;branch_refinements=$state.Metrics.BranchRefinements
            pipeline_slots_at_exit=$state.Ledger.Pipeline.Count;map_leases_at_exit=$state.Ledger.MapLeases.Count
            pipeline_binding_calls=$state.Metrics.PipelineBindingCalls;clear_state_calls=$state.Metrics.ClearStateCalls
            ownership_balanced=$true;events=@($state.Metrics.Events.ToArray())
            unresolved_hresult_bindings=@($state.Pending.Keys | Sort-Object)
        })
    }
    return [pscustomobject][ordered]@{
        sourceCallOwnershipFlowIntegrated=$true
        sourceMapLeaseFlowIntegrated=$true
        controlFlowEvaluator='C1-M1-M4'
        structuredDiagnostics='C1-P1'
        functionCount=$contexts.Count
        callsVisited=$allCalls
        branchJoins=$allJoins
        hresultBranchRefinements=$allRefinements
        ledgerEvents=$allBindings
        addRefEffects=$allAddRefEffects
        releaseEffects=$allReleaseEffects
        mapLeaseStarts=$allMapStarts
        mapLeaseEnds=$allUnmaps
        functionReports=@($reports.ToArray())
        diagnostics=@()
        machineCodeLowering=$false
        generatedPeImage=$false
        nativeRuntimeExecuted=$false
    }
}
) {
            Throw-SharnouC1ComDiagnostic -Code 'COM-001' -Node $Argument -Method $MethodName -VTableSlot ([int]$Call.VTableSlot) -Message 'C4M002 ownership projection requires one function-local materializer argument and the frozen interface type.'
        }
        $ownershipArgument=$materializedArguments[0]
        if($ownershipArgument.Kind -cne 'Variable' -or
           [string]$ownershipArgument.Type -cne ("ComRef<"+[string]$Argument.C4TypeArgument+">") -or
           [int]$ownershipArgument.SymbolId -le 0 -or
           [string]$ownershipArgument.OwnerFunctionId -cne [string]$State.FunctionId) {
            Throw-SharnouC1ComDiagnostic -Code 'COM-001' -Node $ownershipArgument -Method $MethodName -VTableSlot ([int]$Call.VTableSlot) -Message 'C4M002 may borrow only a direct, live, same-function ComRef<T> symbol; temporaries, aliases, and cross-function references are prohibited.'
        }
        $activeScopes=@($Argument.ActiveLexicalScopeIds | ForEach-Object {[int]$_})
        if($activeScopes.Count -lt 1 -or $activeScopes -notcontains [int]$ownershipArgument.OwnerScopeId) {
            Throw-SharnouC1ComDiagnostic -Code 'COM-001' -Node $ownershipArgument -Method $MethodName -VTableSlot ([int]$Call.VTableSlot) -Message 'C4M002 borrowed ComRef<T> must remain inside its owner lexical scope for the complete COM call.'
        }
    }
    $key=Get-SharnouC1ComSymbolKey -Node $ownershipArgument
    if([string]::IsNullOrEmpty($key)){
        Throw-SharnouC1ComDiagnostic -Code 'COM-001' -Node $Argument -Method $MethodName -VTableSlot ([int]$Call.VTableSlot) -Message "Method '$MethodName' requires a direct compiler-owned COM symbol for ownership tracking."
    }
    return $key
}
function Register-SharnouC1PipelineBinding {
    param([object]$State,[string]$Slot,[object]$Argument,[object]$Call,[string]$MethodName)
    $key=Get-SharnouC1ComArgumentTargetSymbol -Argument $Argument -Call $Call -MethodName $MethodName
    $reference=Assert-SharnouC1ComReferenceLive -State $State -SymbolKey $key -Node $Call -MethodName $MethodName
    if([string]$reference.WrapperKind -cnotin @('ComRef','ComOut','ComRefArray')){
        Throw-SharnouC1ComDiagnostic -Code 'COM-009' -Node $Call -Interface $reference.Interface -Method $MethodName -VTableSlot ([int]$Call.VTableSlot) -OwnershipState $reference.State -Message "Pipeline retention requires a typed ComRef/ComOut/ComRefArray source; '$($reference.WrapperKind)' is not retainable."
    }
    Set-SharnouComPipelineBinding -Ledger $State.Ledger -Slot $Slot -Symbol $key
}
function Invoke-SharnouC1PipelineOwnershipEffect {
    param([object]$State,[object]$Call,[object]$Contract)
    $id=[string]$Contract.contractId;$args=@($Call.Arguments);$method=[string]$Call.Name
    switch -CaseSensitive ($id) {
        'ID3D11DeviceContext.IASetInputLayout' {
            Register-SharnouC1PipelineBinding -State $State -Slot 'IA.InputLayout' -Argument $args[0] -Call $Call -MethodName $method
        }
        'ID3D11DeviceContext.VSSetShader' {
            Register-SharnouC1PipelineBinding -State $State -Slot 'VS.Shader' -Argument $args[0] -Call $Call -MethodName $method
        }
        'ID3D11DeviceContext.PSSetShader' {
            Register-SharnouC1PipelineBinding -State $State -Slot 'PS.Shader' -Argument $args[0] -Call $Call -MethodName $method
        }
        'ID3D11DeviceContext.IASetIndexBuffer' {
            Register-SharnouC1PipelineBinding -State $State -Slot 'IA.IndexBuffer' -Argument $args[0] -Call $Call -MethodName $method
        }
        {$_ -in @('ID3D11DeviceContext.IASetVertexBuffers','ID3D11DeviceContext.VSSetConstantBuffers')} {
            $start=Get-SharnouC1ComConstantUInt32 -Expression $args[0] -Call $Call -Purpose 'Pipeline StartSlot'
            $count=Get-SharnouC1ComConstantUInt32 -Expression $args[1] -Call $Call -Purpose 'Pipeline NumBuffers'
            if($count -gt 32 -or ([UInt64]$start+[UInt64]$count) -gt 256){
                Throw-SharnouC1ComDiagnostic -Code 'COM-009' -Node $Call -Method $method -VTableSlot ([int]$Call.VTableSlot) -OwnershipState 'out_of_range' -Message "Pipeline buffer range start=$start count=$count exceeds the bounded C.1 range."
            }
            $prefix=if($id -ceq 'ID3D11DeviceContext.IASetVertexBuffers'){'IA.VertexBuffer'}else{'VS.ConstantBuffer'}
            for($i=[UInt32]0;$i -lt $count;$i++){
                Register-SharnouC1PipelineBinding -State $State -Slot ("$prefix[{0}]" -f ([UInt32]($start+$i))) -Argument $args[2] -Call $Call -MethodName $method
            }
        }
        'ID3D11DeviceContext.OMSetRenderTargets' {
            $count=Get-SharnouC1ComConstantUInt32 -Expression $args[0] -Call $Call -Purpose 'OM NumViews'
            if($count -gt 8){Throw-SharnouC1ComDiagnostic -Code 'COM-009' -Node $Call -Method $method -VTableSlot ([int]$Call.VTableSlot) -OwnershipState 'out_of_range' -Message "OM render-target count $count exceeds the D3D11 eight-target bound."}
            for($i=[UInt32]0;$i -lt $count;$i++){
                Register-SharnouC1PipelineBinding -State $State -Slot ("OM.RenderTarget[{0}]" -f $i) -Argument $args[1] -Call $Call -MethodName $method
            }
        }
        default {
            Throw-SharnouC1ComDiagnostic -Code 'COM-009' -Node $Call -Method $method -VTableSlot ([int]$Call.VTableSlot) -OwnershipState 'unsupported_binding' -Message "No C.1 pipeline retention rule is registered for '$id'."
        }
    }
}
function Invoke-SharnouC1ComMethodCall {
    param([object]$State,[object]$Call,[bool]$CaptureHResult=$false)
    $State.Metrics.CallsVisited=[int]$State.Metrics.CallsVisited+1
    $State.Metrics.Events.Add([pscustomobject][ordered]@{
        operation='ComMethodCall';contract_id=[string]$Call.ContractId;interface=[string]$Call.ReceiverInterface
        method=[string]$Call.Name;vtable_slot=[int]$Call.VTableSlot;line=[int]$Call.Line;column=[int]$Call.Column
    })
    $contractId=[string]$Call.ContractId
    if(-not $script:ComMethodMap.ContainsKey($contractId)){
        Throw-SharnouC1ComDiagnostic -Code 'COM-003' -Node $Call -Interface ([string]$Call.ReceiverInterface) -Method ([string]$Call.Name) -VTableSlot ([int]$Call.VTableSlot) -Message "ComMethodCall '$contractId' is absent from the frozen manifest."
    }
    $contract=$script:ComMethodMap[$contractId]
    $needsHResultRefinement=(@($contract.ownershipEffects) -contains 'acquires_typed_out_ref_on_success' -or @($contract.ownershipEffects) -contains 'creates_mapping_lease_on_success')
    if($needsHResultRefinement -and -not $CaptureHResult){
        Throw-SharnouC1ComDiagnostic -Code 'COM-003' -Node $Call -Interface ([string]$Call.ReceiverInterface) -Method ([string]$Call.Name) -VTableSlot ([int]$Call.VTableSlot) -Message "Ownership-producing HRESULT call '$contractId' must be assigned to an HRESULT variable and refined by a success/failure control-flow branch."
    }
    if([int]$Call.VTableSlot -ne [int]$contract.slot){
        Throw-SharnouC1ComDiagnostic -Code 'COM-003' -Node $Call -Interface ([string]$Call.ReceiverInterface) -Method ([string]$Call.Name) -VTableSlot ([int]$Call.VTableSlot) -Message "AST vtable slot $($Call.VTableSlot) does not match manifest slot $($contract.slot) for '$contractId'."
    }
    $receiverKey=Get-SharnouC1ComSymbolKey -Node $Call.Left
    $receiver=Assert-SharnouC1ComReferenceLive -State $State -SymbolKey $receiverKey -Node $Call -MethodName ([string]$Call.Name) -ForRelease:([string]$Call.ContractId -ceq 'IUnknown.Release')
    $parameters=@($contract.parameters);$arguments=@($Call.Arguments)
    if($parameters.Count -ne $arguments.Count){
        Throw-SharnouC1ComDiagnostic -Code 'COM-003' -Node $Call -Interface $receiver.Interface -Method ([string]$Call.Name) -VTableSlot ([int]$Call.VTableSlot) -OwnershipState $receiver.State -Message "AST argument count does not match frozen contract '$contractId'."
    }
    for($i=0;$i -lt $parameters.Count;$i++){
        if([string]$parameters[$i].shape -ceq 'typed_com_ref' -or [string]$parameters[$i].shape -ceq 'bounded_com_ref_array'){
            $key=Get-SharnouC1ComArgumentTargetSymbol -Argument $arguments[$i] -Call $Call -MethodName ([string]$Call.Name)
            $null=Assert-SharnouC1ComReferenceLive -State $State -SymbolKey $key -Node $Call -MethodName ([string]$Call.Name)
        }
    }
    $scope=Get-SharnouC1ComCurrentScopeId -Call $Call -FallbackScopeId $State.RootScopeId
    $contractId=[string]$contract.contractId
    if($contractId -ceq 'IUnknown.AddRef'){
        $null=Add-SharnouComReferenceToken -Ledger $State.Ledger -Symbol $receiverKey
        $receiver.TokenScopes.Add([int]$scope);$receiver.EverOwned=$true
        $State.Metrics.AddRefEffects=[int]$State.Metrics.AddRefEffects+1
        $State.Metrics.Events.Add([pscustomobject]@{operation='AddRef';symbol=$receiverKey;line=[int]$Call.Line;column=[int]$Call.Column})
        return $null
    }
    if($contractId -ceq 'IUnknown.Release'){
        if($receiver.TokenScopes.Count -le 0){
            Assert-SharnouC1ComReferenceLive -State $State -SymbolKey $receiverKey -Node $Call -MethodName 'Release' -ForRelease
        }
        if($receiver.Tokens -le 0){
            Throw-SharnouC1ComDiagnostic -Code 'COM-005' -Node $Call -Interface $receiver.Interface -Method 'Release' -VTableSlot ([int]$Call.VTableSlot) -OwnershipState $receiver.State -Message 'Release has no matching caller-owned AddRef/acquisition token.'
        }
        $null=Release-SharnouComReferenceToken -Ledger $State.Ledger -Symbol $receiverKey
        $receiver.TokenScopes.RemoveAt($receiver.TokenScopes.Count-1)
        $State.Metrics.ReleaseEffects=[int]$State.Metrics.ReleaseEffects+1
        $State.Metrics.Events.Add([pscustomobject]@{operation='Release';symbol=$receiverKey;line=[int]$Call.Line;column=[int]$Call.Column})
        if($receiver.Tokens -eq 0 -and -not $receiver.BorrowedAnchor){$receiver.EverReleased=$true}
        return $null
    }
    if($contractId -ceq 'ID3D11DeviceContext.ClearState'){
        try{Clear-SharnouComPipelineBindings -Ledger $State.Ledger}
        catch{Throw-SharnouC1ComDiagnostic -Code 'COM-009' -Node $Call -Interface $receiver.Interface -Method 'ClearState' -VTableSlot ([int]$Call.VTableSlot) -OwnershipState 'pipeline_inconsistent' -Message $_.Exception.Message}
        $State.Metrics.ClearStateCalls=[int]$State.Metrics.ClearStateCalls+1
        $State.Metrics.Events.Add([pscustomobject]@{operation='ClearState';line=[int]$Call.Line;column=[int]$Call.Column})
        return $null
    }
    if($contractId -ceq 'ID3D11DeviceContext.Unmap'){
        $resourceKey=Get-SharnouC1ComArgumentTargetSymbol -Argument $arguments[0] -Call $Call -MethodName 'Unmap'
        $subresource=Get-SharnouC1ComConstantUInt32 -Expression $arguments[1] -Call $Call -Purpose 'Unmap Subresource'
        $leaseKey="$resourceKey|$subresource"
        if(-not $State.Ledger.MapLeases.ContainsKey($leaseKey)){
            Throw-SharnouC1ComDiagnostic -Code 'COM-010' -Node $Call -Interface $receiver.Interface -Method 'Unmap' -VTableSlot ([int]$Call.VTableSlot) -OwnershipState 'no_active_lease' -Message "Unmatched, failed-branch, or duplicate Unmap for (resource symbol $resourceKey, subresource $subresource)."
        }
        $lease=$State.Ledger.MapLeases[$leaseKey]
        if(-not (Test-LexicalScopeDescendantOrSame -ScopeId $scope -AncestorScopeId ([int]$lease.scope_id))){
            Throw-SharnouC1ComDiagnostic -Code 'COM-010' -Node $Call -Interface $receiver.Interface -Method 'Unmap' -VTableSlot ([int]$Call.VTableSlot) -OwnershipState 'expired_lease' -Message "Unmap escaped the lexical Map lease scope $($lease.scope_id)."
        }
        try{End-SharnouComMapLease -Ledger $State.Ledger -ResourceSymbol $resourceKey -Subresource $subresource -ScopeId ([int]$lease.scope_id)}
        catch{Throw-SharnouC1ComDiagnostic -Code 'COM-010' -Node $Call -Interface $receiver.Interface -Method 'Unmap' -VTableSlot ([int]$Call.VTableSlot) -OwnershipState 'lease_mismatch' -Message $_.Exception.Message}
        $State.Metrics.MapLeaseEnds=[int]$State.Metrics.MapLeaseEnds+1
        $State.Metrics.Events.Add([pscustomobject]@{operation='Unmap';resource_symbol=$resourceKey;subresource=[UInt32]$subresource;line=[int]$Call.Line;column=[int]$Call.Column})
        return $null
    }
    $pipelineEffect=@($contract.ownershipEffects | Where-Object {[string]$_ -like 'retains_pipeline_ref:*'})
    if($pipelineEffect.Count -gt 0){
        Invoke-SharnouC1PipelineOwnershipEffect -State $State -Call $Call -Contract $contract
        $State.Metrics.PipelineBindingCalls=[int]$State.Metrics.PipelineBindingCalls+1
        $State.Metrics.Events.Add([pscustomobject]@{operation='PipelineBinding';contract_id=$contractId;line=[int]$Call.Line;column=[int]$Call.Column})
        return $null
    }
    if($CaptureHResult -and [string]$contract.return.type -ceq 'HRESULT'){
        if(@($contract.ownershipEffects) -contains 'acquires_typed_out_ref_on_success'){
            $outputs=[Collections.Generic.List[object]]::new()
            for($i=0;$i -lt $parameters.Count;$i++){
                if([string]$parameters[$i].shape -cne 'typed_com_out_cell'){continue}
                $key=Get-SharnouC1ComArgumentTargetSymbol -Argument $arguments[$i] -Call $Call -MethodName ([string]$Call.Name)
                $outRef=Get-SharnouC1ComSymbolRecord -State $State -SymbolKey $key -Node $Call -MethodName ([string]$Call.Name)
                if([string]$outRef.WrapperKind -cne 'ComOut' -or [string]$outRef.State -cne 'null'){
                    Throw-SharnouC1ComDiagnostic -Code 'COM-004' -Node $Call -Interface $outRef.Interface -Method ([string]$Call.Name) -VTableSlot ([int]$Call.VTableSlot) -OwnershipState $outRef.State -Message "Output cell for '$contractId' must be a null-initialized ComOut<$($outRef.Interface)> before the call."
                }
                $outputs.Add([pscustomobject]@{symbol=$key;interface=[string]$outRef.Interface})
            }
            if($outputs.Count -gt 0){return [pscustomobject]@{Kind='ComOut';Call=$Call;Outputs=$outputs.ToArray()}}
        }
        if(@($contract.ownershipEffects) -contains 'creates_mapping_lease_on_success'){
            $resourceKey=Get-SharnouC1ComArgumentTargetSymbol -Argument $arguments[0] -Call $Call -MethodName 'Map'
            $subresource=Get-SharnouC1ComConstantUInt32 -Expression $arguments[1] -Call $Call -Purpose 'Map Subresource'
            return [pscustomobject]@{Kind='Map';Call=$Call;ResourceSymbol=$resourceKey;Subresource=$subresource}
        }
    }
    return $null
}
function Complete-SharnouC1ComPendingResult {
    param([object]$State,[object]$Pending,[bool]$Succeeded,[int]$SuccessScopeId,[object]$IfNode)
    if([string]$Pending.Kind -ceq 'ComOut'){
        foreach($output in @($Pending.Outputs)){
            try{
                $reference=Complete-SharnouComOut -Ledger $State.Ledger -Symbol ([string]$output.symbol) -HResultSucceeded $Succeeded -OutputWasInitiallyNull $true -OutputIsNull (-not $Succeeded) -ExpectedInterface ([string]$output.interface)
                if($Succeeded){
                    $reference.TokenScopes.Add([int]$SuccessScopeId);$reference.EverOwned=$true
                }
            }catch{
                $ref=$State.Ledger.References[[string]$output.symbol]
                Throw-SharnouC1ComDiagnostic -Code 'COM-004' -Node $Pending.Call -Interface $ref.Interface -Method ([string]$Pending.Call.Name) -VTableSlot ([int]$Pending.Call.VTableSlot) -OwnershipState $ref.State -Message $_.Exception.Message
            }
        }
        return
    }
    if([string]$Pending.Kind -ceq 'Map' -and $Succeeded){
        try{
            $null=Start-SharnouComMapLease -Ledger $State.Ledger -ResourceSymbol ([string]$Pending.ResourceSymbol) -Subresource ([UInt32]$Pending.Subresource) -HResultSucceeded $true -ScopeId $SuccessScopeId
            $State.Metrics.MapLeaseStarts=[int]$State.Metrics.MapLeaseStarts+1
            $State.Metrics.Events.Add([pscustomobject]@{operation='Map';resource_symbol=[string]$Pending.ResourceSymbol;subresource=[UInt32]$Pending.Subresource;line=[int]$Pending.Call.Line;column=[int]$Pending.Call.Column})
        }catch{
            Throw-SharnouC1ComDiagnostic -Code 'COM-010' -Node $Pending.Call -Interface ([string]$Pending.Call.ReceiverInterface) -Method 'Map' -VTableSlot ([int]$Pending.Call.VTableSlot) -OwnershipState 'duplicate_or_invalid_lease' -Message $_.Exception.Message
        }
    }
}
function Get-SharnouC1HResultBranchFact {
    param([object]$Condition)
    if([string]$Condition.Kind -cne 'Comparison'){return $null}
    $op=[string]$Condition.Operator
    if($op -notin @('>=','<')){return $null}
    $left=$Condition.Left;$right=$Condition.Right
    if([string]$left.Kind -ceq 'Variable'){
        $constant=Get-ConstantValue -Node $right
        if($constant.Known -and [long]$constant.Value -eq 0){
            return [pscustomobject]@{SymbolId=[int]$left.SymbolId;TrueOutcome=$(if($op -ceq '>='){'success'}else{'failure'})}
        }
    }
    if([string]$right.Kind -ceq 'Variable'){
        $constant=Get-ConstantValue -Node $left
        if($constant.Known -and [long]$constant.Value -eq 0){
            # 0 <= hr is equivalent to hr >= 0; the supported '<' form is not symmetric here.
            if($op -ceq '<'){return [pscustomobject]@{SymbolId=[int]$right.SymbolId;TrueOutcome='failure'}}
        }
    }
    return $null
}
function Assert-SharnouC1ComScopeExit {
    param([object]$State,[int]$ScopeId,[object]$Node,[bool]$FunctionExit=$false)
    foreach($reference in $State.Ledger.References.Values){
        foreach($tokenScope in @($reference.TokenScopes.ToArray())){
            if($FunctionExit -or (Test-LexicalScopeDescendantOrSame -ScopeId ([int]$tokenScope) -AncestorScopeId $ScopeId)){
                Throw-SharnouC1ComDiagnostic -Code 'COM-008' -Node $Node -Interface $reference.Interface -Method '' -OwnershipState ("owned;tokens={0}" -f $reference.Tokens) -Message "Owned COM token leaked at lexical scope exit: symbol '$($reference.Symbol)', acquisition scope $tokenScope, outstanding owned tokens $($reference.TokenScopes.Count)."
            }
        }
    }
    foreach($key in @($State.Ledger.MapLeases.Keys)){
        $lease=$State.Ledger.MapLeases[$key]
        if($FunctionExit -or (Test-LexicalScopeDescendantOrSame -ScopeId ([int]$lease.scope_id) -AncestorScopeId $ScopeId)){
            Throw-SharnouC1ComDiagnostic -Code 'COM-010' -Node $Node -Method 'Map' -OwnershipState 'lease_active' -Message "Unclosed Map lease on (resource, subresource): '$key' at lexical scope exit."
        }
    }
}
function Join-SharnouC1ComStates {
    param([object]$ThenState,[object]$ElseState,[object]$IfNode)
    $leftKeys=@($ThenState.Ledger.References.Keys | Sort-Object -CaseSensitive)
    $rightKeys=@($ElseState.Ledger.References.Keys | Sort-Object -CaseSensitive)
    if(($leftKeys -join '|') -cne ($rightKeys -join '|')){
        Throw-SharnouC1ComDiagnostic -Code 'COM-011' -Node $IfNode -OwnershipState 'symbol_set_mismatch' -Message 'COM ownership symbol sets differ across control-flow branches.'
    }
    foreach($key in $leftKeys){
        $a=$ThenState.Ledger.References[$key];$b=$ElseState.Ledger.References[$key]
        $same=($a.Interface -ceq $b.Interface -and $a.Tokens -eq $b.Tokens -and $a.BorrowedAnchor -eq $b.BorrowedAnchor -and $a.PipelineRetains -eq $b.PipelineRetains -and (@($a.TokenScopes.ToArray()) -join ',') -ceq (@($b.TokenScopes.ToArray()) -join ','))
        if(-not $same){
            Throw-SharnouC1ComDiagnostic -Code 'COM-011' -Node $IfNode -Interface $a.Interface -OwnershipState ("then={0}/{1};else={2}/{3}" -f $a.State,$a.Tokens,$b.State,$b.Tokens) -Message "COM ownership state differs across if/else join for symbol '$key'."
        }
        $a.EverReleased=([bool]$a.EverReleased -or [bool]$b.EverReleased)
        $a.EverOwned=([bool]$a.EverOwned -or [bool]$b.EverOwned)
        if([int]$a.Tokens -eq 0 -and -not [bool]$a.BorrowedAnchor -and [int]$a.PipelineRetains -eq 0){
            if($a.State -ceq 'consumed_or_released' -or $b.State -ceq 'consumed_or_released'){$a.State='consumed_or_released'}else{$a.State='null'}
        }
    }
    if($ThenState.Ledger.Pipeline.Count -ne $ElseState.Ledger.Pipeline.Count){
        Throw-SharnouC1ComDiagnostic -Code 'COM-011' -Node $IfNode -OwnershipState 'pipeline_slot_mismatch' -Message 'Pipeline bindings differ at the if/else ownership join.'
    }
    foreach($slot in $ThenState.Ledger.Pipeline.Keys){
        if(-not $ElseState.Ledger.Pipeline.ContainsKey($slot) -or $ThenState.Ledger.Pipeline[$slot] -cne $ElseState.Ledger.Pipeline[$slot]){
            Throw-SharnouC1ComDiagnostic -Code 'COM-011' -Node $IfNode -OwnershipState 'pipeline_binding_mismatch' -Message "Pipeline binding differs at slot '$slot' across control-flow branches."
        }
    }
    if($ThenState.Ledger.MapLeases.Count -ne $ElseState.Ledger.MapLeases.Count){
        Throw-SharnouC1ComDiagnostic -Code 'COM-011' -Node $IfNode -OwnershipState 'map_lease_mismatch' -Message 'Map lease sets differ at the if/else ownership join.'
    }
    foreach($key in $ThenState.Ledger.MapLeases.Keys){
        if(-not $ElseState.Ledger.MapLeases.ContainsKey($key) -or [int]$ThenState.Ledger.MapLeases[$key].scope_id -ne [int]$ElseState.Ledger.MapLeases[$key].scope_id){
            Throw-SharnouC1ComDiagnostic -Code 'COM-011' -Node $IfNode -OwnershipState 'map_lease_mismatch' -Message "Map lease '$key' differs across control-flow branches."
        }
    }
    if(($ThenState.Pending.Keys | Sort-Object) -join '|' -cne (($ElseState.Pending.Keys | Sort-Object) -join '|')){
        Throw-SharnouC1ComDiagnostic -Code 'COM-011' -Node $IfNode -OwnershipState 'pending_hresult_mismatch' -Message 'Pending HRESULT ownership effects differ across control-flow branches.'
    }
    $ThenState.BranchJoins=[int]$ThenState.BranchJoins+1
    $ThenState.Metrics.BranchJoins=[int]$ThenState.Metrics.BranchJoins+1
    return $ThenState
}
function Invoke-SharnouC1ComExpression {
    param([object]$State,[object]$Expression,[bool]$CaptureHResult=$false)
    if($null -eq $Expression){return $null}
    if([string]$Expression.Kind -ceq 'ComMethodCall'){
        return (Invoke-SharnouC1ComMethodCall -State $State -Call $Expression -CaptureHResult $CaptureHResult)
    }
    if($null -ne $Expression.PSObject.Properties['Left']){$null=Invoke-SharnouC1ComExpression -State $State -Expression $Expression.Left}
    if($null -ne $Expression.PSObject.Properties['Right']){$null=Invoke-SharnouC1ComExpression -State $State -Expression $Expression.Right}
    if($null -ne $Expression.PSObject.Properties['Operand']){$null=Invoke-SharnouC1ComExpression -State $State -Expression $Expression.Operand}
    foreach($argument in @($Expression.Arguments)){$null=Invoke-SharnouC1ComExpression -State $State -Expression $argument}
    return $null
}
function Invoke-SharnouC1ComStatements {
    param([object]$State,[object[]]$Statements,[int]$ScopeId)
    foreach($statement in @($Statements)){
        switch -CaseSensitive ([string]$statement.Kind){
            'Let' {
                if([string]$statement.Expression.Kind -ceq 'ComMethodCall'){
                    $pending=Invoke-SharnouC1ComMethodCall -State $State -Call $statement.Expression -CaptureHResult ([string]$statement.Expression.Type -ceq 'Integer')
                    if($null -ne $pending){$State.Pending[[int]$statement.SymbolId]=$pending}
                }else{$null=Invoke-SharnouC1ComExpression -State $State -Expression $statement.Expression}
            }
            'Assign' {
                if($null -ne $statement.Expression -and [string]$statement.Expression.Kind -ceq 'ComMethodCall'){
                    $pending=Invoke-SharnouC1ComMethodCall -State $State -Call $statement.Expression -CaptureHResult ([string]$statement.Expression.Type -ceq 'Integer')
                    if($null -ne $pending){$State.Pending[[int]$statement.SymbolId]=$pending}
                }else{$null=Invoke-SharnouC1ComExpression -State $State -Expression $statement.Expression}
            }
            'ComCallStatement' {$null=Invoke-SharnouC1ComMethodCall -State $State -Call $statement.Expression -CaptureHResult $false}
            'Return' {$null=Invoke-SharnouC1ComExpression -State $State -Expression $statement.Expression}
            'Print' {$null=Invoke-SharnouC1ComExpression -State $State -Expression $statement.Expression}
            'NativeStructFieldStore' {$null=Invoke-SharnouC1ComExpression -State $State -Expression $statement.Expression}
            'Block' {
                $State=Invoke-SharnouC1ComStatements -State $State -Statements @($statement.Statements) -ScopeId ([int]$statement.ScopeId)
                Assert-SharnouC1ComScopeExit -State $State -ScopeId ([int]$statement.ScopeId) -Node $statement
            }
            'If' {
                $thenState=Copy-SharnouC1ComState -State $State
                $elseState=Copy-SharnouC1ComState -State $State
                $fact=Get-SharnouC1HResultBranchFact -Condition $statement.Expression
                if($null -ne $fact -and $State.Pending.ContainsKey([int]$fact.SymbolId)){
                    $pending=$State.Pending[[int]$fact.SymbolId]
                    $thenSucceeded=([string]$fact.TrueOutcome -ceq 'success')
                    $parentScope=if($null -ne $statement.PSObject.Properties['ParentScopeId']){[int]$statement.ParentScopeId}else{$ScopeId}
                    $thenOutcome=if($thenSucceeded){$true}else{$false}
                    $elseOutcome=-not $thenOutcome
                    $thenSuccessScope=if($thenSucceeded -and [int]$statement.ThenScopeId -gt 0){[int]$statement.ThenScopeId}else{if(-not $thenSucceeded -and [int]$statement.ElseScopeId -gt 0){[int]$statement.ElseScopeId}else{$parentScope}}
                    $elseSuccessScope=if(-not $thenSucceeded -and [int]$statement.ElseScopeId -gt 0){[int]$statement.ElseScopeId}else{if($thenSucceeded -and [int]$statement.ThenScopeId -gt 0){[int]$statement.ThenScopeId}else{$parentScope}}
                    if($thenSucceeded){Complete-SharnouC1ComPendingResult -State $thenState -Pending $pending -Succeeded $true -SuccessScopeId $thenSuccessScope -IfNode $statement}
                    else{Complete-SharnouC1ComPendingResult -State $thenState -Pending $pending -Succeeded $false -SuccessScopeId $thenSuccessScope -IfNode $statement}
                    if(-not $thenSucceeded){Complete-SharnouC1ComPendingResult -State $elseState -Pending $pending -Succeeded $true -SuccessScopeId $elseSuccessScope -IfNode $statement}
                    else{Complete-SharnouC1ComPendingResult -State $elseState -Pending $pending -Succeeded $false -SuccessScopeId $elseSuccessScope -IfNode $statement}
                    $null=$thenState.Pending.Remove([int]$fact.SymbolId)
                    $null=$elseState.Pending.Remove([int]$fact.SymbolId)
                    $State.Metrics.BranchRefinements=[int]$State.Metrics.BranchRefinements+1
                }
                $thenState=Invoke-SharnouC1ComStatements -State $thenState -Statements @($statement.Statements) -ScopeId ([int]$statement.ThenScopeId)
                if([int]$statement.ThenScopeId -gt 0){Assert-SharnouC1ComScopeExit -State $thenState -ScopeId ([int]$statement.ThenScopeId) -Node $statement}
                if([int]$statement.ElseScopeId -gt 0){
                    $elseState=Invoke-SharnouC1ComStatements -State $elseState -Statements @($statement.ElseStatements) -ScopeId ([int]$statement.ElseScopeId)
                    Assert-SharnouC1ComScopeExit -State $elseState -ScopeId ([int]$statement.ElseScopeId) -Node $statement
                }else{
                    $elseState=Invoke-SharnouC1ComStatements -State $elseState -Statements @($statement.ElseStatements) -ScopeId $ScopeId
                }
                $State=Join-SharnouC1ComStates -ThenState $thenState -ElseState $elseState -IfNode $statement
                $State.BranchRefinements=[int]$State.BranchRefinements
            }
            'While' {
                $before=Copy-SharnouC1ComState -State $State
                $loop=Copy-SharnouC1ComState -State $State
                $loop=Invoke-SharnouC1ComStatements -State $loop -Statements @($statement.Statements) -ScopeId ([int]$statement.BodyScopeId)
                Assert-SharnouC1ComScopeExit -State $loop -ScopeId ([int]$statement.BodyScopeId) -Node $statement
                $State=Join-SharnouC1ComStates -ThenState $before -ElseState $loop -IfNode $statement
            }
            default {
                if($null -ne $statement.Expression){$null=Invoke-SharnouC1ComExpression -State $State -Expression $statement.Expression}
            }
        }
    }
    return $State
}
function Invoke-SharnouC1ComOwnershipAnalysis {
    param(
        [Parameter(Mandatory=$true)][AllowEmptyCollection()][object[]]$FunctionRecords,
        [Parameter(Mandatory=$true)][AllowEmptyCollection()][object[]]$SymbolRecords,
        [Parameter(Mandatory=$true)][object]$MainContext,
        [Parameter(Mandatory=$true)][AllowEmptyCollection()][object[]]$MainStatements
    )
    $reports=[Collections.Generic.List[object]]::new()
    $allCalls=0;$allJoins=0;$allRefinements=0;$allBindings=0;$allMapStarts=0;$allUnmaps=0;$allReleaseEffects=0;$allAddRefEffects=0
    $contexts=[Collections.Generic.List[object]]::new()
    foreach($function in @($FunctionRecords)){
        if($null -ne $function.Context){
            $contexts.Add([pscustomobject]@{FunctionId=[string]$function.Context.FunctionId;RootScopeId=[int]$function.Context.RootScopeId;Statements=@($function.Context.Statements.ToArray());ReturnExpression=$function.ReturnExpression;Name=[string]$function.Name})
        }
    }
    if($null -ne $MainContext){
        $contexts.Add([pscustomobject]@{FunctionId=[string]$MainContext.FunctionId;RootScopeId=[int]$MainContext.RootScopeId;Statements=@($MainStatements);ReturnExpression=$null;Name='__entry'})
    }
    foreach($context in $contexts){
        $state=New-SharnouC1ComState -FunctionId $context.FunctionId -RootScopeId $context.RootScopeId -SymbolRecords $SymbolRecords
        $state=Invoke-SharnouC1ComStatements -State $state -Statements @($context.Statements) -ScopeId $context.RootScopeId
        if($null -ne $context.ReturnExpression){$null=Invoke-SharnouC1ComExpression -State $state -Expression $context.ReturnExpression}
        foreach($pendingKey in @($state.Pending.Keys)){
            $pending=$state.Pending[[int]$pendingKey]
            if([string]$pending.Kind -ceq 'ComOut'){
                Throw-SharnouC1ComDiagnostic -Code 'COM-008' -Node $pending.Call -Interface ([string]$pending.Call.ReceiverInterface) -Method ([string]$pending.Call.Name) -VTableSlot ([int]$pending.Call.VTableSlot) -OwnershipState 'unrefined_hresult_output' -Message "HRESULT from '$($pending.Call.ContractId)' was not success/failure-refined; the COM output may contain an untracked owned reference."
            }
            if([string]$pending.Kind -ceq 'Map'){
                Throw-SharnouC1ComDiagnostic -Code 'COM-010' -Node $pending.Call -Interface ([string]$pending.Call.ReceiverInterface) -Method 'Map' -VTableSlot ([int]$pending.Call.VTableSlot) -OwnershipState 'unrefined_hresult_map' -Message 'Map HRESULT was not success/failure-refined; mapping lease ownership cannot be determined.'
            }
        }
        Assert-SharnouC1ComScopeExit -State $state -ScopeId $context.RootScopeId -Node $context -FunctionExit $true
        foreach($reference in $state.Ledger.References.Values){
            if([int]$reference.Tokens -gt [int]$reference.PipelineRetains){
                Throw-SharnouC1ComDiagnostic -Code 'COM-008' -Node $context -Interface $reference.Interface -OwnershipState ("tokens={0};pipeline={1}" -f $reference.Tokens,$reference.PipelineRetains) -Message "Function '$($context.Name)' exits with outstanding COM ownership on symbol '$($reference.Symbol)'."
            }
        }
        if($state.Ledger.Pipeline.Count -gt 0){
            $slots=@($state.Ledger.Pipeline.Keys)
            Throw-SharnouC1ComDiagnostic -Code 'COM-009' -Node $context -OwnershipState 'pipeline_retained' -Message "Function '$($context.Name)' exits with retained pipeline bindings: $($slots -join ', '). ClearState or replace every retained slot before exit."
        }
        if($state.Ledger.MapLeases.Count -gt 0){
            Throw-SharnouC1ComDiagnostic -Code 'COM-010' -Node $context -OwnershipState 'lease_active' -Message "Function '$($context.Name)' exits with open Map leases: $(@($state.Ledger.MapLeases.Keys) -join ', ')."
        }
        $null=Assert-SharnouComOwnershipBalanced -Ledger $state.Ledger
        $allCalls += [int]$state.Metrics.CallsVisited
        $allJoins += [int]$state.Metrics.BranchJoins
        $allRefinements += [int]$state.Metrics.BranchRefinements
        $allBindings += [int]$state.Metrics.Events.Count
        $allMapStarts += [int]$state.Metrics.MapLeaseStarts
        $allUnmaps += [int]$state.Metrics.MapLeaseEnds
        $allReleaseEffects += [int]$state.Metrics.ReleaseEffects
        $allAddRefEffects += [int]$state.Metrics.AddRefEffects
        $reports.Add([pscustomobject][ordered]@{
            function=$context.Name;function_id=$context.FunctionId;com_references=$state.Ledger.References.Count
            calls_visited=$state.Metrics.CallsVisited;branch_joins=$state.Metrics.BranchJoins;branch_refinements=$state.Metrics.BranchRefinements
            pipeline_slots_at_exit=$state.Ledger.Pipeline.Count;map_leases_at_exit=$state.Ledger.MapLeases.Count
            pipeline_binding_calls=$state.Metrics.PipelineBindingCalls;clear_state_calls=$state.Metrics.ClearStateCalls
            ownership_balanced=$true;events=@($state.Metrics.Events.ToArray())
            unresolved_hresult_bindings=@($state.Pending.Keys | Sort-Object)
        })
    }
    return [pscustomobject][ordered]@{
        sourceCallOwnershipFlowIntegrated=$true
        sourceMapLeaseFlowIntegrated=$true
        controlFlowEvaluator='C1-M1-M4'
        structuredDiagnostics='C1-P1'
        functionCount=$contexts.Count
        callsVisited=$allCalls
        branchJoins=$allJoins
        hresultBranchRefinements=$allRefinements
        ledgerEvents=$allBindings
        addRefEffects=$allAddRefEffects
        releaseEffects=$allReleaseEffects
        mapLeaseStarts=$allMapStarts
        mapLeaseEnds=$allUnmaps
        functionReports=@($reports.ToArray())
        diagnostics=@()
        machineCodeLowering=$false
        generatedPeImage=$false
        nativeRuntimeExecuted=$false
    }
}
