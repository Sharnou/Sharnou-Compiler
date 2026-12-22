# C.1 manifest-bound COM call syntax and method-resolution helpers.
# Dot-sourced by Stage0/SharnouCompiler.ps1 after the frozen COM registries are loaded.

function Read-SharnouC1AdditionalParameterType {
    param([object[]]$Tokens,[ref]$Index)
    $cursor=[int]$Index.Value
    if($cursor -ge $Tokens.Length){return $null}
    $token=$Tokens[$cursor]
    $genericNames=@('ComRefArray','NullOnly','NullOnlyArray','NativeStructArrayRef','NativeBufferDataRef')
    if($token.Kind -eq 'Identifier' -and $token.Text -cin $genericNames){
        if($token.Text -cin @('ComRefArray','NullOnly','NullOnlyArray') -and -not ($script:Tri02cComAstOnlyEnabled -or $script:Tri02cComVtableLoweringEnabled)){Throw-SourceError -Line $token.Line -Column $token.Column -Message 'COM array/null-only parameter types require -Tri02cComAstOnly or -EnableTri02cComVtableLowering.'}
        $generic=[string]$token.Text;$cursor++
        if($cursor -ge $Tokens.Length -or $Tokens[$cursor].Text -cne '<'){
            Throw-SourceError -Line $token.Line -Column $token.Column -Message "$generic<T> requires an explicit target identity."
        }
        $cursor++
        if($cursor -ge $Tokens.Length -or $Tokens[$cursor].Kind -ne 'Identifier'){
            $bad=$Tokens[[Math]::Min($cursor,$Tokens.Length-1)]
            Throw-SourceError -Line $bad.Line -Column $bad.Column -Message "$generic<T> requires a named target identity."
        }
        $target=[string]$Tokens[$cursor].Text;$targetToken=$Tokens[$cursor];$cursor++
        if($cursor -ge $Tokens.Length -or $Tokens[$cursor].Text -cne '>'){
            $bad=$Tokens[[Math]::Min($cursor,$Tokens.Length-1)]
            Throw-SourceError -Line $bad.Line -Column $bad.Column -Message "Expected > after $generic target."
        }
        $cursor++
        if($generic -ceq 'ComRefArray' -and -not $script:ComInterfaceMap.ContainsKey($target)){
            Throw-SourceError -Line $targetToken.Line -Column $targetToken.Column -Message "ComRefArray target '$target' is not a registered COM interface."
        }
        if($generic -ceq 'NativeStructArrayRef' -and ($null -eq $script:NativeStructLayoutRegistry -or -not $script:NativeStructLayoutRegistry.Layouts.ContainsKey($target))){
            Throw-SourceError -Line $targetToken.Line -Column $targetToken.Column -Message "NativeStructArrayRef target '$target' is not a registered Win64 structure."
        }
        if($generic -ceq 'NativeBufferDataRef' -and $target -cne 'U8'){
            Throw-SourceError -Line $targetToken.Line -Column $targetToken.Column -Message 'NativeBufferDataRef currently supports only U8.'
        }
        if($generic -in @('NullOnly','NullOnlyArray')){
            $known=@($script:Win64ComManifest.methods | ForEach-Object {$_.parameters} | ForEach-Object {[string]$_.type} | Where-Object {$_ -match '^(NullOnly|NullOnlyArray)<.+>$'})
            if($known -notcontains "$generic<$target>"){
                Throw-SourceError -Line $targetToken.Line -Column $targetToken.Column -Message "$generic target '$target' is not present in a frozen method parameter contract."
            }
        }
        $Index.Value=$cursor
        return "$generic<$target>"
    }
    if($token.Kind -eq 'Identifier' -and $token.Text -cin @('NativeU32ArrayRef','NativeFloat4Ref')){
        $Index.Value=$cursor+1
        return [string]$token.Text
    }
    return $null
}

function Resolve-SharnouComMethodContract {
    param([string]$ReceiverInterface,[string]$MethodName,[int]$Line=1,[int]$Column=1)
    if(-not $script:ComInterfaceMap.ContainsKey($ReceiverInterface)){
        Throw-SharnouC1ComDiagnostic -Code 'COM-001' -Node $null -Interface $ReceiverInterface -Method $MethodName -Message "COM receiver interface '$ReceiverInterface' is not registered."
    }
    $visited=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $cursor=$ReceiverInterface
    while(-not [string]::IsNullOrEmpty($cursor)){
        if(-not $visited.Add($cursor)){Throw-SharnouC1ComDiagnostic -Code 'COM-002' -Node $null -Interface $ReceiverInterface -Method $MethodName -Message "COM inheritance cycle while resolving '$ReceiverInterface.$MethodName'."}
        $matches=@($script:Win64ComManifest.methods | Where-Object {[string]$_.interface -ceq $cursor -and [string]$_.name -ceq $MethodName})
        if($matches.Count -gt 1){Throw-SharnouC1ComDiagnostic -Code 'COM-002' -Node $null -Interface $cursor -Method $MethodName -Message "COM method '$MethodName' is ambiguous on '$cursor'."}
        if($matches.Count -eq 1){
            $method=$matches[0];$total=[int]$script:ComInterfaceMap[$ReceiverInterface].totalSlotCount
            if([int]$method.slot -lt 0 -or [int]$method.slot -ge $total){
                Throw-SharnouC1ComDiagnostic -Code 'COM-003' -Node $null -Interface $ReceiverInterface -Method $MethodName -VTableSlot ([int]$method.slot) -Message "COM contract '$($method.contractId)' has slot $($method.slot) outside '$ReceiverInterface'."
            }
            return [pscustomobject]@{Contract=$method;ReceiverInterface=$ReceiverInterface;DeclaringInterface=$cursor;IsInherited=($cursor -cne $ReceiverInterface);VTableSlot=[int]$method.slot}
        }
        $cursor=[string]$script:ComInterfaceMap[$cursor].parent
    }
    Throw-SharnouC1ComDiagnostic -Code 'COM-002' -Node $null -Interface $ReceiverInterface -Method $MethodName -Message "COM method '$MethodName' is not declared by '$ReceiverInterface' or its registered base interfaces."
}

function Test-SharnouComMethodArgument {
    param([object]$Argument,[object]$ParameterContract)
    $expected=[string]$ParameterContract.type
    if(Test-SharnouC4MaterializerExpression -Expression $Argument){return (Test-SharnouC4MaterializerArgument -Argument $Argument -Parameter $ParameterContract)}
    $actual=[string]$Argument.Type

    if($expected -match '^ComRef<([A-Za-z_][A-Za-z0-9_]*)>$'){
        return ($actual -ceq $expected -and $Argument.Kind -ceq 'Variable')
    }
    if($expected -ceq 'ComOut<T>'){
        return ($actual -match '^ComOut<[A-Za-z_][A-Za-z0-9_]*>$' -and $Argument.Kind -in @('Variable','ComOutExpression'))
    }
    if($expected -ceq 'RegisteredIID<T>'){
        return ($actual -match '^RegisteredIID<[A-Za-z_][A-Za-z0-9_]*>$' -and $Argument.Kind -in @('Variable','RegisteredIIDExpression'))
    }
    if($expected -match '^ComOut<([A-Za-z_][A-Za-z0-9_]*)>$'){
        return ($actual -ceq $expected -and $Argument.Kind -in @('Variable','ComOutExpression'))
    }
    if($expected -match '^RegisteredIID<([A-Za-z_][A-Za-z0-9_]*)>$'){
        return ($actual -ceq $expected -and $Argument.Kind -in @('Variable','RegisteredIIDExpression'))
    }
    if($expected -match '^(ComRefArray|NullOnly|NullOnlyArray|NativeStructArrayRef)<([A-Za-z_][A-Za-z0-9_]*)>$'){
        return ($actual -ceq $expected -and $Argument.Kind -ceq 'Variable')
    }
    if($expected -match '^NativeStructRef<([A-Za-z_][A-Za-z0-9_]*)>$'){
        $target=[string]$Matches[1]
        if($actual -ceq $expected){return ($Argument.Kind -ceq 'Variable')}
        return ($actual -ceq "NativeStruct<$target>" -and $Argument.Kind -ceq 'Variable' -and [int]$Argument.SymbolId -gt 0)
    }
    if($expected -ceq 'NativeBufferDataRef<U8>'){
        if($Argument.Kind -cne 'Variable' -or [string]$actual -cne $expected){return ($actual -ceq 'NativeBuffer<U8>' -and $Argument.Kind -ceq 'Variable')}
        if($script:C4RuntimeProbeEnabled){
            return ($null -ne $Argument.PSObject.Properties['C4IntrinsicId'] -and
                    [string]$Argument.C4IntrinsicId -ceq 'C4I004' -and
                    $null -ne $Argument.PSObject.Properties['C4FixtureId'] -and
                    [int]$Argument.C4FixtureId -in @(0,1,2) -and
                    [string]$Argument.OwnerFunctionId -ceq [string]$script:ActiveContext.FunctionId)
        }
        return $true
    }
    if($expected -in @('NativeU32ArrayRef','NativeFloat4Ref')){
        return ($actual -ceq $expected -and $Argument.Kind -ceq 'Variable')
    }
    if($expected -match '^(UINT|INT|U64|D3D11_[A-Za-z0-9_]+|DXGI_[A-Za-z0-9_]+)$'){
        return ($actual -ceq 'Integer')
    }
    return $false
}

function New-SharnouComVariableNode {
    param([object]$Symbol,[object]$Token)
    $node=New-AstNode -Kind 'Variable' -Type ([string]$Symbol.Type) -Name ([string]$Symbol.Name) -Slot ([int]$Symbol.Slot) -Line $Token.Line -Column $Token.Column
    $node | Add-Member -NotePropertyName SymbolId -NotePropertyValue ([int]$Symbol.SymbolId)
    $node | Add-Member -NotePropertyName OwnerScopeId -NotePropertyValue ([int]$Symbol.OwnerScopeId)
    $node | Add-Member -NotePropertyName OwnerFunctionId -NotePropertyValue ([string]$Symbol.OwnerFunctionId)
    foreach($provenanceName in @('C4IntrinsicId','C4FixtureId')){
        if($null -ne $Symbol.PSObject.Properties[$provenanceName]){
            $node | Add-Member -NotePropertyName $provenanceName -NotePropertyValue $Symbol.PSObject.Properties[$provenanceName].Value
        }
    }
    return $node
}

function New-SharnouComMethodCallNode {
    param([object]$Receiver,[string]$MethodName,[object[]]$CallArguments,[string]$SyntaxForm,[int]$Line=1,[int]$Column=1)
    if(-not ($script:Tri02cComAstOnlyEnabled -or $script:Tri02cComVtableLoweringEnabled)){Throw-SourceError -Line $Line -Column $Column -Message 'COM method-call syntax requires -Tri02cComAstOnly or -EnableTri02cComVtableLowering.'}
    $rm=[regex]::Match([string]$Receiver.Type,'^(ComRef|ComOut)<([A-Za-z_][A-Za-z0-9_]*)>$')
    if(-not $rm.Success -or $Receiver.Kind -cne 'Variable'){
        Throw-SharnouC1ComDiagnostic -Code 'COM-001' -Node $Receiver -Interface ([string]$Receiver.Type) -Method $MethodName -Message "COM receiver must be a direct ComRef<T> or ComOut<T> variable; received '$($Receiver.Type)'."
    }
    $receiverWrapper=[string]$rm.Groups[1].Value
    $iface=[string]$rm.Groups[2].Value
    $resolved=Resolve-SharnouComMethodContract -ReceiverInterface $iface -MethodName $MethodName -Line $Line -Column $Column
    $contract=$resolved.Contract;$parameters=@($contract.parameters)
    if($CallArguments.Count -ne $parameters.Count){
        Throw-SourceError -Line $Line -Column $Column -Message "COM method '$($contract.contractId)' at vtable slot $($contract.slot) expects $($parameters.Count) argument(s), received $($CallArguments.Count)."
    }
    for($i=0;$i -lt $parameters.Count;$i++){
        $arg=$CallArguments[$i]
        if(-not (Test-SharnouComMethodArgument -Argument $arg -ParameterContract $parameters[$i])){
            Throw-SharnouC1ComDiagnostic -Code 'COM-003' -Node $arg -Interface $iface -Method $MethodName -VTableSlot ([int]$contract.slot) -Message "Argument $($i+1) of '$($contract.contractId)' at vtable slot $($contract.slot) requires '$($parameters[$i].type)', not '$($arg.Type)'."
        }
    }
    $genericTarget=''
    if([string]$contract.contractId -ceq 'IUnknown.QueryInterface'){
        $iid=[regex]::Match([string]$CallArguments[0].Type,'^RegisteredIID<([A-Za-z_][A-Za-z0-9_]*)>$')
        $out=[regex]::Match([string]$CallArguments[1].Type,'^ComOut<([A-Za-z_][A-Za-z0-9_]*)>$')
        if(-not $iid.Success -or -not $out.Success -or $iid.Groups[1].Value -cne $out.Groups[1].Value){
            Throw-SharnouC1ComDiagnostic -Code 'COM-003' -Node $CallArguments[0] -Interface $iface -Method 'QueryInterface' -VTableSlot 0 -Message 'IUnknown.QueryInterface at vtable slot 0 requires matching RegisteredIID<T> and ComOut<T> targets.'
        }
        $genericTarget=[string]$iid.Groups[1].Value
        $allowed=@($parameters[0].allowedInterfaces | ForEach-Object {[string]$_})
        if($allowed -notcontains $genericTarget){Throw-SourceError -Line $CallArguments[0].Line -Column $CallArguments[0].Column -Message "QueryInterface does not permit registered target '$genericTarget'."}
    }
    $returnType=if([string]$contract.return.type -ceq 'void'){'Void'}else{'Integer'}
    $node=New-AstNode -Kind 'ComMethodCall' -Type $returnType -Name $MethodName -Left $Receiver -Arguments $CallArguments -Line $Line -Column $Column
    $node | Add-Member -NotePropertyName AstNodeKind -NotePropertyValue 'ComMethodCall'
    $node | Add-Member -NotePropertyName ReceiverInterface -NotePropertyValue $iface
    $node | Add-Member -NotePropertyName DeclaringInterface -NotePropertyValue ([string]$resolved.DeclaringInterface)
    $node | Add-Member -NotePropertyName ContractId -NotePropertyValue ([string]$contract.contractId)
    $node | Add-Member -NotePropertyName VTableSlot -NotePropertyValue ([int]$resolved.VTableSlot)
    $node | Add-Member -NotePropertyName IsInheritedDispatch -NotePropertyValue ([bool]$resolved.IsInherited)
    $node | Add-Member -NotePropertyName GenericInterfaceTarget -NotePropertyValue $genericTarget
    $node | Add-Member -NotePropertyName FunctionId -NotePropertyValue ([string]$script:ActiveContext.FunctionId)
    $node | Add-Member -NotePropertyName ActiveLexicalScopeIds -NotePropertyValue (@($script:ScopeStack.ToArray()))
    $script:ComMethodCallRecords.Add([pscustomobject][ordered]@{
        syntax_form=$SyntaxForm;receiver_symbol=[string]$Receiver.Name;receiver_interface=$iface;receiver_wrapper=$receiverWrapper
        declaring_interface=[string]$resolved.DeclaringInterface;method=$MethodName;contract_id=[string]$contract.contractId
        vtable_slot=[int]$resolved.VTableSlot;inherited_dispatch=[bool]$resolved.IsInherited;generic_interface_target=$genericTarget
        argument_count=$CallArguments.Count;return_type=[string]$contract.return.type;line=[int]$Line;column=[int]$Column
    })
    return $node
}

function Read-SharnouComGenericInterfaceArgument {
    param([string]$IntrinsicName,[int]$Line=1,[int]$Column=1)
    $null=Expect-Text -Text '<' -Description "'<' after $IntrinsicName"
    $target=Get-CurrentToken
    if($target.Kind -ne 'Identifier'){Throw-SourceError -Line $target.Line -Column $target.Column -Message "$IntrinsicName<T> requires a named registered interface."}
    $targetName=[string]$target.Text;Move-NextToken|Out-Null
    $null=Expect-Text -Text '>' -Description "'>' after $IntrinsicName interface"
    if(-not $script:ComInterfaceMap.ContainsKey($targetName)){Throw-SourceError -Line $target.Line -Column $target.Column -Message "$IntrinsicName target '$targetName' is not registered."}
    return $targetName
}

function Try-Parse-SharnouC1ComPrimary {
    param([string]$Name,[object]$Token)
    if($Name -cin @('c4_null_ptr','c4_com_array_1','c4_u32_array_1','c4_float4_from_fixture','c4_viewport_1','c4_input_element_desc_1')){
        if(-not $script:C4RuntimeProbeEnabled -or [int]$script:C4ComArgumentParseDepth -le 0){
            Throw-SourceError -Line $Token.Line -Column $Token.Column -Message 'C4M001-C4M006 are direct, non-escaping C.2 arguments only in the C4 profile.'
        }
        $map=@{c4_null_ptr='C4M001';c4_com_array_1='C4M002';c4_u32_array_1='C4M003';c4_float4_from_fixture='C4M004';c4_viewport_1='C4M005';c4_input_element_desc_1='C4M006'}
        $id=[string]$map[$Name];$target=''
        if($Name -in @('c4_null_ptr','c4_com_array_1')){$target=Read-SharnouC4MaterializerTypeArgument -MaterializerName $Name -Token $Token}
        $null=Expect-Text -Text '(' -Description "'(' after $Name"
        $argsList=[Collections.Generic.List[object]]::new()
        if(-not (Test-CurrentText ')')){while($true){$argsList.Add((Parse-Expression));if(Test-CurrentText ','){Move-NextToken|Out-Null;continue};break}}
        $null=Expect-Text -Text ')' -Description "')' after $Name arguments"
        $ret=switch -CaseSensitive ($id){'C4M001'{"NativePtr<$target>"};'C4M002'{"ComRefArray<$target>"};'C4M003'{'NativeU32ArrayRef'};'C4M004'{'NativeFloat4Ref'};'C4M005'{'NativeStructArrayRef<D3D11_VIEWPORT>'};'C4M006'{'NativeStructArrayRef<D3D11_INPUT_ELEMENT_DESC>'}}
        $need=switch -CaseSensitive ($id){'C4M001'{0};'C4M002'{1};'C4M003'{1};'C4M004'{1};'C4M005'{6};'C4M006'{0}}
        if($argsList.Count -ne $need){Throw-SourceError -Line $Token.Line -Column $Token.Column -Message "$Name expects exactly $need argument(s)."}
        switch -CaseSensitive ($id){
            'C4M002' {$v=$argsList[0];if($v.Kind -cne 'Variable' -or [string]$v.Type -cne ("ComRef<"+$target+">") -or [string]$v.OwnerFunctionId -cne [string]$script:ActiveContext.FunctionId){Throw-SourceError -Line $v.Line -Column $v.Column -Message 'C4M002 requires a direct function-owned ComRef<T>; no AddRef/Release occurs.'}}
            'C4M003' {$v=Get-ConstantValue -Node $argsList[0];if(-not $v.Known -or $v.Type -cne 'Integer' -or [long]$v.Value -lt 0 -or [long]$v.Value -gt [long][UInt32]::MaxValue){Throw-SourceError -Line $Token.Line -Column $Token.Column -Message 'C4M003 requires a compile-time U32 value.'}}
            'C4M004' {$fx=$argsList[0];$ok=$false;if($fx.Kind -ceq 'Call' -and [string]$fx.Builtin -ceq 'C4Intrinsic' -and [string]$fx.C4IntrinsicId -ceq 'C4I004' -and @($fx.Arguments).Count -eq 1){$v=Get-ConstantValue -Node $fx.Arguments[0];$ok=($v.Known -and $v.Type -ceq 'Integer' -and [long]$v.Value -eq 2)};if(-not $ok){Throw-SourceError -Line $Token.Line -Column $Token.Column -Message 'C4M004 accepts only direct C4I004 fixture-2 (.rdata+48).'}}
            'C4M005' {foreach($v in $argsList){if($v.Kind -cne 'Float' -or [single]::IsNaN([single]$v.Value) -or [single]::IsInfinity([single]$v.Value)){Throw-SourceError -Line $v.Line -Column $v.Column -Message 'C4M005 requires six finite binary32 constants.'}};$w=[single]$argsList[2].Value;$h=[single]$argsList[3].Value;$lo=[single]$argsList[4].Value;$hi=[single]$argsList[5].Value;if($w -le 0 -or $h -le 0 -or $lo -lt 0 -or $hi -gt 1 -or $lo -gt $hi){Throw-SourceError -Line $Token.Line -Column $Token.Column -Message 'C4M005 requires positive dimensions and 0 <= MinDepth <= MaxDepth <= 1.'}}
        }
        $node=New-AstNode -Kind 'C4Materializer' -Type $ret -Name $Name -Arguments ($argsList.ToArray()) -Line $Token.Line -Column $Token.Column
        $node|Add-Member -NotePropertyName C4MaterializerId -NotePropertyValue $id
        $node|Add-Member -NotePropertyName C4MaterializerTarget -NotePropertyValue $target
        $node|Add-Member -NotePropertyName C4MaterializerOwnerFunctionId -NotePropertyValue ([string]$script:ActiveContext.FunctionId)
        $node|Add-Member -NotePropertyName C4MaterializerOwnerScopeId -NotePropertyValue ([int](Get-CurrentLexicalScopeId))
        $node|Add-Member -NotePropertyName C4MaterializerScratchSlots -NotePropertyValue (Get-SharnouC4MaterializerScratchSlots -MaterializerId $id)
        return $node
    }
    if($Name -in @('com_out','registered_iid')){
        if(-not ($script:Tri02cComAstOnlyEnabled -or $script:Tri02cComVtableLoweringEnabled)){Throw-SourceError -Line $Token.Line -Column $Token.Column -Message "$Name<T> requires -Tri02cComAstOnly or -EnableTri02cComVtableLowering."}
        $target=Read-SharnouComGenericInterfaceArgument -IntrinsicName $Name -Line $Token.Line -Column $Token.Column
        $type=if($Name -ceq 'com_out'){"ComOut<$target>"}else{"RegisteredIID<$target>"}
        $null=Expect-Text -Text '(' -Description "'(' after $Name type argument"
        if($Name -ceq 'com_out'){
            $cell=Parse-Expression;$null=Expect-Text -Text ')' -Description "')' after com_out cell"
            $cellStorageKind='ComOutLocal'
            if($cell.Kind -cne 'Variable' -or [string]$cell.OwnerFunctionId -cne [string]$script:ActiveContext.FunctionId){
                Throw-SourceError -Line $cell.Line -Column $cell.Column -Message "com_out<$target>(cell) requires one direct, function-owned storage variable."
            }
            if([string]$cell.Type -cne $type){
                if(-not $script:C4RuntimeProbeEnabled -or [string]$cell.Type -cne 'NativeBuffer<U8>'){
                    Throw-SourceError -Line $cell.Line -Column $cell.Column -Message "com_out<$target>(cell) requires ComOut<$target>; only C4-profile writable NativeBuffer<U8> backing cells are additionally permitted."
                }
                $requests=@($script:ActiveContext.NativeBufferRequests | Where-Object {
                    [int]$_.symbol_id -eq [int]$cell.SymbolId -and
                    [string]$_.owner_function_id -ceq [string]$script:ActiveContext.FunctionId
                })
                if($requests.Count -ne 1 -or [int]$requests[0].capacity_bytes -lt 8 -or
                   [string]$requests[0].access -notin @('write_only','read_write')){
                    Throw-SourceError -Line $cell.Line -Column $cell.Column -Message 'C4 ComOut backing must be one direct, writable, function-local NativeBuffer<U8> with at least eight payload bytes.'
                }
                $cellStorageKind='NativeBufferPayload'
            }
            $node=New-AstNode -Kind 'ComOutExpression' -Type $type -Operand $cell -Line $Token.Line -Column $Token.Column
            $node | Add-Member -NotePropertyName TargetInterface -NotePropertyValue $target
            $node | Add-Member -NotePropertyName CellSymbolId -NotePropertyValue ([int]$cell.SymbolId)
            $node | Add-Member -NotePropertyName CellStorageKind -NotePropertyValue $cellStorageKind
            $node | Add-Member -NotePropertyName OwnerFunctionId -NotePropertyValue ([string]$script:ActiveContext.FunctionId)
            $node | Add-Member -NotePropertyName OwnerScopeId -NotePropertyValue ([int](Get-CurrentLexicalScopeId))
            $script:ComExpressionRecords.Add([pscustomobject]@{kind='ComOut';target_interface=$target;cell_symbol_id=[int]$cell.SymbolId;cell_storage_kind=$cellStorageKind;line=[int]$Token.Line;column=[int]$Token.Column})
            return $node
        }
        $null=Expect-Text -Text ')' -Description "')' after registered_iid; no arguments are permitted"
        $node=New-AstNode -Kind 'RegisteredIIDExpression' -Type $type -Line $Token.Line -Column $Token.Column
        $node | Add-Member -NotePropertyName TargetInterface -NotePropertyValue $target
        $script:ComExpressionRecords.Add([pscustomobject]@{kind='RegisteredIID';target_interface=$target;line=[int]$Token.Line;column=[int]$Token.Column})
        return $node
    }
    if($Name -ceq 'com_call'){
        if(-not ($script:Tri02cComAstOnlyEnabled -or $script:Tri02cComVtableLoweringEnabled)){Throw-SourceError -Line $Token.Line -Column $Token.Column -Message 'com_call requires -Tri02cComAstOnly or -EnableTri02cComVtableLowering.'}
        $null=Expect-Text -Text '(' -Description "'(' after com_call"
        $receiver=Parse-Expression;$null=Expect-Text -Text ',' -Description "',' after com_call receiver"
        $method=Get-CurrentToken
        if($method.Kind -ne 'Identifier'){Throw-SourceError -Line $method.Line -Column $method.Column -Message 'com_call requires a registered method identifier; arbitrary vtable slots and function pointers are prohibited.'}
        $methodName=[string]$method.Text;Move-NextToken|Out-Null
        $arguments=[Collections.Generic.List[object]]::new()
        $script:C4ComArgumentParseDepth++
        try { while(Test-CurrentText ','){Move-NextToken|Out-Null;$arguments.Add((Parse-Expression))} }
        finally { $script:C4ComArgumentParseDepth-- }
        $null=Expect-Text -Text ')' -Description "')' after com_call arguments"
        return (New-SharnouComMethodCallNode -Receiver $receiver -MethodName $methodName -CallArguments ($arguments.ToArray()) -SyntaxForm 'com_call' -Line $Token.Line -Column $Token.Column)
    }
    if(Test-CurrentText '.'){
        if(-not ($script:Tri02cComAstOnlyEnabled -or $script:Tri02cComVtableLoweringEnabled)){Throw-SourceError -Line $Token.Line -Column $Token.Column -Message 'Typed COM member calls require -Tri02cComAstOnly or -EnableTri02cComVtableLowering.'}
        $symbol=Find-Variable -Name $Name
        if($null -eq $symbol){Throw-SourceError -Line $Token.Line -Column $Token.Column -Message "COM receiver '$Name' is not a declared variable."}
        $receiver=New-SharnouComVariableNode -Symbol $symbol -Token $Token
        Move-NextToken|Out-Null
        $method=Get-CurrentToken
        if($method.Kind -ne 'Identifier'){Throw-SourceError -Line $method.Line -Column $method.Column -Message 'Expected a registered COM method name after receiver dot.'}
        $methodName=[string]$method.Text;Move-NextToken|Out-Null
        $null=Expect-Text -Text '(' -Description "'(' after COM method name"
        $arguments=[Collections.Generic.List[object]]::new()
        $script:C4ComArgumentParseDepth++
        try {
            if(-not (Test-CurrentText ')')){
                while($true){$arguments.Add((Parse-Expression));if(Test-CurrentText ','){Move-NextToken|Out-Null;continue};break}
            }
        } finally { $script:C4ComArgumentParseDepth-- }
        $null=Expect-Text -Text ')' -Description "')' after COM method arguments"
        return (New-SharnouComMethodCallNode -Receiver $receiver -MethodName $methodName -CallArguments ($arguments.ToArray()) -SyntaxForm 'typed_member' -Line $Token.Line -Column $Token.Column)
    }
    return $null
}

function Assert-SharnouComMethodContractRegistry {
    if(@($script:Win64ComManifest.methods).Count -ne 26 -or $script:ComMethodMap.Count -ne 26){throw 'C.1 requires exactly the frozen 26-method COM contract set.'}
    foreach($method in @($script:Win64ComManifest.methods)){
        $resolved=Resolve-SharnouComMethodContract -ReceiverInterface ([string]$method.interface) -MethodName ([string]$method.name)
        if([string]$resolved.Contract.contractId -cne [string]$method.contractId -or [int]$resolved.VTableSlot -ne [int]$method.slot){
            throw "C.1 method resolver failed frozen contract '$($method.contractId)'."
        }
    }
    return 26
}

# TRI-0.2C C4-only names and pointer-result adapters.

if($null -eq $script:C4ComArgumentParseDepth){$script:C4ComArgumentParseDepth=0}

function Read-SharnouC4MaterializerTypeArgument {
    param([string]$MaterializerName,[object]$Token)
    if(-not $script:C4RuntimeProbeEnabled -or $MaterializerName -cnotin @('c4_null_ptr','c4_com_array_1')){
        Throw-SourceError -Line $Token.Line -Column $Token.Column -Message 'C4 materializer generic types require the C4 runtime-probe profile.'
    }
    $null=Expect-Text -Text '<' -Description "'<' before C4 materializer target"
    $target=Get-CurrentToken
    if($target.Kind -ne 'Identifier'){Throw-SourceError -Line $target.Line -Column $target.Column -Message "$MaterializerName<T> requires one named target."}
    $targetName=[string]$target.Text
    Move-NextToken | Out-Null
    $null=Expect-Text -Text '>' -Description "'>' after C4 materializer target"
    if($MaterializerName -ceq 'c4_com_array_1'){
        if(-not $script:ComInterfaceMap.ContainsKey($targetName)){Throw-SourceError -Line $target.Line -Column $target.Column -Message "c4_com_array_1 target '$targetName' is not registered."}
    }else{
        $allowed=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
        foreach($method in @($script:Win64ComManifest.methods)){
            foreach($parameter in @($method.parameters)){
                $shape=[string]$parameter.shape
                $nullable=($null -ne $parameter.PSObject.Properties['nullable'] -and [bool]$parameter.nullable)
                if(-not $nullable -and $shape -notin @('null_only_interface_slot','null_only_array')){continue}
                $match=[regex]::Match([string]$parameter.type,'^[A-Za-z0-9_]+<([A-Za-z_][A-Za-z0-9_]*)>$')
                if($match.Success){[void]$allowed.Add([string]$match.Groups[1].Value)}
            }
        }
        if(-not $allowed.Contains($targetName)){Throw-SourceError -Line $target.Line -Column $target.Column -Message "c4_null_ptr target '$targetName' is not nullable/null-only in the frozen COM contract."}
    }
    return $targetName
}

function Test-SharnouC4MaterializerExpression {
    param([object]$Expression)
    return ($script:C4RuntimeProbeEnabled -and $null -ne $Expression -and [string]$Expression.Kind -ceq 'C4Materializer')
}

function Test-SharnouC4MaterializerArgument {
    param([object]$Argument,[object]$Parameter)
    if(-not (Test-SharnouC4MaterializerExpression -Expression $Argument)){return $false}
    if([string]$Argument.C4MaterializerOwnerFunctionId -cne [string]$script:ActiveContext.FunctionId -or
       [int]$Argument.C4MaterializerOwnerScopeId -notin @($script:ScopeStack.ToArray())){return $false}
    $type=[string]$Parameter.type
    switch -CaseSensitive ([string]$Argument.C4MaterializerId){
        'C4M001' {
            $nullable=($null -ne $Parameter.PSObject.Properties['nullable'] -and [bool]$Parameter.nullable)
            if(-not $nullable -and [string]$Parameter.shape -notin @('null_only_interface_slot','null_only_array')){return $false}
            $m=[regex]::Match($type,'^[A-Za-z0-9_]+<([A-Za-z_][A-Za-z0-9_]*)>$')
            return ($m.Success -and [string]$Argument.C4MaterializerTarget -ceq [string]$m.Groups[1].Value -and [string]$Argument.Type -ceq ('NativePtr<'+[string]$Argument.C4MaterializerTarget+'>'))
        }
        'C4M002' {
            $m=[regex]::Match($type,'^ComRefArray<([A-Za-z_][A-Za-z0-9_]*)>$')
            if(-not $m.Success -or [string]$Argument.Type -cne $type -or @($Argument.Arguments).Count -ne 1){return $false}
            $v=$Argument.Arguments[0]
            return ($v.Kind -ceq 'Variable' -and [string]$v.Type -ceq ('ComRef<'+[string]$m.Groups[1].Value+'>') -and [string]$v.OwnerFunctionId -ceq [string]$script:ActiveContext.FunctionId)
        }
        'C4M003' {
            if($type -cne 'NativeU32ArrayRef' -or [string]$Argument.Type -cne $type -or @($Argument.Arguments).Count -ne 1){return $false}
            $v=Get-ConstantValue -Node $Argument.Arguments[0]
            return ($v.Known -and $v.Type -ceq 'Integer' -and [long]$v.Value -ge 0 -and [long]$v.Value -le [long][UInt32]::MaxValue)
        }
        'C4M004' {
            if($type -cne 'NativeFloat4Ref' -or [string]$Argument.Type -cne $type -or @($Argument.Arguments).Count -ne 1){return $false}
            $fixture=$Argument.Arguments[0]
            if($fixture.Kind -cne 'Call' -or [string]$fixture.Builtin -cne 'C4Intrinsic' -or [string]$fixture.C4IntrinsicId -cne 'C4I004' -or @($fixture.Arguments).Count -ne 1){return $false}
            $v=Get-ConstantValue -Node $fixture.Arguments[0]
            return ($v.Known -and $v.Type -ceq 'Integer' -and [long]$v.Value -eq 2)
        }
        'C4M005' {
            if($type -cne 'NativeStructArrayRef<D3D11_VIEWPORT>' -or [string]$Argument.Type -cne $type -or @($Argument.Arguments).Count -ne 6){return $false}
            foreach($v in @($Argument.Arguments)){if($v.Kind -cne 'Float' -or [single]::IsNaN([single]$v.Value) -or [single]::IsInfinity([single]$v.Value)){return $false}}
            $w=[single]$Argument.Arguments[2].Value
            $h=[single]$Argument.Arguments[3].Value
            $lo=[single]$Argument.Arguments[4].Value
            $hi=[single]$Argument.Arguments[5].Value
            return ($w -gt 0 -and $h -gt 0 -and $lo -ge 0 -and $hi -le 1 -and $lo -le $hi)
        }
        'C4M006' {
            return ($type -ceq 'NativeStructArrayRef<D3D11_INPUT_ELEMENT_DESC>' -and [string]$Argument.Type -ceq $type -and @($Argument.Arguments).Count -eq 0)
        }
        default {return $false}
    }
}

function Test-SharnouC4IntrinsicName {
    param([string]$Name)
    if (-not $script:C4RuntimeProbeEnabled) { return $false }
    return ($Name -cin @('c4_probe_init_frame','c4_probe_view','c4_probe_set_hresult_mode','c4_probe_fixture_ptr','c4_probe_trace_header','c4_probe_diag_counters','c4_probe_export_frame_stdout'))
}
function Test-SharnouC4OverlayStructName {
    param([string]$Name)
    return ($script:C4RuntimeProbeEnabled -and $Name -cin @('C4_TRACE_HEADER_V1','C4_DIAG_COUNTERS_V1'))
}
function Read-SharnouC4InterfaceTypeArgument {
    param([string]$IntrinsicName,[object]$Token)
    if (-not (Test-SharnouC4IntrinsicName -Name $IntrinsicName) -or $IntrinsicName -cnotin @('c4_probe_view','c4_probe_set_hresult_mode')) {
        Throw-SourceError -Line $Token.Line -Column $Token.Column -Message 'Only c4_probe_view<T> and c4_probe_set_hresult_mode<T> accept a C4 COM interface type argument.'
    }
    $null=Expect-Text -Text '<' -Description "'<' before the C4 COM interface type argument"
    $target=Get-CurrentToken
    if ($target.Kind -ne 'Identifier' -or -not $script:ComInterfaceMap.ContainsKey([string]$target.Text)) {
        Throw-SourceError -Line $target.Line -Column $target.Column -Message 'C4 generic type argument must name one of the sixteen registered COM interfaces.'
    }
    $targetName=[string]$target.Text
    Move-NextToken | Out-Null
    $null=Expect-Text -Text '>' -Description "'>' after the C4 COM interface type argument"
    return $targetName
}
function Test-SharnouC4PointerResultExpression {
    param([object]$Expression)
    if (-not $script:C4RuntimeProbeEnabled -or $null -eq $Expression -or $Expression.Kind -cne 'Call' -or [string]$Expression.Builtin -cne 'C4Intrinsic' -or $null -eq $Expression.PSObject.Properties['C4IntrinsicId']) { return $false }
    switch ([string]$Expression.C4IntrinsicId) {
        'C4I002' {
            if ($null -eq $Expression.PSObject.Properties['C4TypeArgument']) { return $false }
            $interfaceName=[string]$Expression.C4TypeArgument
            return ($script:ComInterfaceMap.ContainsKey($interfaceName) -and [string]$Expression.Type -ceq "ComRef<$interfaceName>")
        }
        'C4I004' { return ([string]$Expression.Type -ceq 'NativeBufferDataRef<U8>') }
        'C4I005' { return ([string]$Expression.Type -ceq 'NativeStructRef<C4_TRACE_HEADER_V1>' -and (Test-SharnouC4OverlayStructName 'C4_TRACE_HEADER_V1') -and $null -ne $Expression.PSObject.Properties['NativeStructLayoutDescriptor'] -and [string]$Expression.NativeStructLayoutDescriptor.Name -ceq 'C4_TRACE_HEADER_V1') }
        'C4I006' { return ([string]$Expression.Type -ceq 'NativeStructRef<C4_DIAG_COUNTERS_V1>' -and (Test-SharnouC4OverlayStructName 'C4_DIAG_COUNTERS_V1') -and $null -ne $Expression.PSObject.Properties['NativeStructLayoutDescriptor'] -and [string]$Expression.NativeStructLayoutDescriptor.Name -ceq 'C4_DIAG_COUNTERS_V1') }
        default { return $false }
    }
}

