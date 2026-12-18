# C.1 manifest-bound COM call syntax and method-resolution helpers.
# Dot-sourced by Stage0/SharnouCompiler.ps1 after the frozen COM registries are loaded.

function Read-SharnouC1AdditionalParameterType {
    param([object[]]$Tokens,[ref]$Index)
    $cursor=[int]$Index.Value
    if($cursor -ge $Tokens.Length){return $null}
    $token=$Tokens[$cursor]
    $genericNames=@('ComRefArray','NullOnly','NullOnlyArray','NativeStructArrayRef','NativeBufferDataRef')
    if($token.Kind -eq 'Identifier' -and $token.Text -cin $genericNames){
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
        Throw-SourceError -Line $Line -Column $Column -Message "COM receiver interface '$ReceiverInterface' is not registered."
    }
    $visited=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $cursor=$ReceiverInterface
    while(-not [string]::IsNullOrEmpty($cursor)){
        if(-not $visited.Add($cursor)){Throw-SourceError -Line $Line -Column $Column -Message "COM inheritance cycle while resolving '$ReceiverInterface.$MethodName'."}
        $matches=@($script:Win64ComManifest.methods | Where-Object {[string]$_.interface -ceq $cursor -and [string]$_.name -ceq $MethodName})
        if($matches.Count -gt 1){Throw-SourceError -Line $Line -Column $Column -Message "COM method '$MethodName' is ambiguous on '$cursor'."}
        if($matches.Count -eq 1){
            $method=$matches[0];$total=[int]$script:ComInterfaceMap[$ReceiverInterface].totalSlotCount
            if([int]$method.slot -lt 0 -or [int]$method.slot -ge $total){
                Throw-SourceError -Line $Line -Column $Column -Message "COM contract '$($method.contractId)' has slot $($method.slot) outside '$ReceiverInterface'."
            }
            return [pscustomobject]@{Contract=$method;ReceiverInterface=$ReceiverInterface;DeclaringInterface=$cursor;IsInherited=($cursor -cne $ReceiverInterface);VTableSlot=[int]$method.slot}
        }
        $cursor=[string]$script:ComInterfaceMap[$cursor].parent
    }
    Throw-SourceError -Line $Line -Column $Column -Message "COM method '$MethodName' is not declared by '$ReceiverInterface' or its registered base interfaces."
}

function Test-SharnouComMethodArgument {
    param([object]$Argument,[object]$ParameterContract)
    $expected=[string]$ParameterContract.type;$actual=[string]$Argument.Type
    if($expected -match '^ComRef<([A-Za-z_][A-Za-z0-9_]*)>$'){return ($actual -ceq $expected -and $Argument.Kind -ceq 'Variable')}
    if($expected -ceq 'ComOut<T>'){
        return ([regex]::IsMatch($actual,'^ComOut<[A-Za-z_][A-Za-z0-9_]*>
    if($expected -match '^(ComRefArray|NullOnly|NullOnlyArray|NativeStructArrayRef)<([A-Za-z_][A-Za-z0-9_]*)>$'){return ($actual -ceq $expected -and $Argument.Kind -ceq 'Variable')}
    if($expected -match '^NativeStructRef<([A-Za-z_][A-Za-z0-9_]*)>$'){
        $target=[string]$Matches[1]
        if($actual -ceq $expected){return ($Argument.Kind -ceq 'Variable')}
        return ($actual -ceq "NativeStruct<$target>" -and $Argument.Kind -ceq 'Variable' -and [int]$Argument.SymbolId -gt 0)
    }
    if($expected -ceq 'NativeBufferDataRef<U8>'){return (($actual -ceq $expected -or $actual -ceq 'NativeBuffer<U8>') -and $Argument.Kind -ceq 'Variable')}
    if($expected -in @('NativeU32ArrayRef','NativeFloat4Ref')){return ($actual -ceq $expected -and $Argument.Kind -ceq 'Variable')}
    if($expected -match '^(UINT|INT|U64|D3D11_[A-Za-z0-9_]+|DXGI_[A-Za-z0-9_]+)$'){return ($actual -ceq 'Integer')}
    return $false
}

function New-SharnouComVariableNode {
    param([object]$Symbol,[object]$Token)
    $node=New-AstNode -Kind 'Variable' -Type ([string]$Symbol.Type) -Name ([string]$Symbol.Name) -Slot ([int]$Symbol.Slot) -Line $Token.Line -Column $Token.Column
    $node | Add-Member -NotePropertyName SymbolId -NotePropertyValue ([int]$Symbol.SymbolId)
    $node | Add-Member -NotePropertyName OwnerScopeId -NotePropertyValue ([int]$Symbol.OwnerScopeId)
    $node | Add-Member -NotePropertyName OwnerFunctionId -NotePropertyValue ([string]$Symbol.OwnerFunctionId)
    return $node
}

function New-SharnouComMethodCallNode {
    param([object]$Receiver,[string]$MethodName,[object[]]$CallArguments,[string]$SyntaxForm,[int]$Line=1,[int]$Column=1)
    if(-not $script:Tri02cComAstOnlyEnabled){Throw-SourceError -Line $Line -Column $Column -Message 'COM method-call syntax is restricted to PRE_EMISSION_C1.'}
    $rm=[regex]::Match([string]$Receiver.Type,'^ComRef<([A-Za-z_][A-Za-z0-9_]*)>$')
    if(-not $rm.Success -or $Receiver.Kind -cne 'Variable'){
        Throw-SourceError -Line $Receiver.Line -Column $Receiver.Column -Message "COM receiver must be a direct ComRef<T> variable; received '$($Receiver.Type)'."
    }
    $iface=[string]$rm.Groups[1].Value
    $resolved=Resolve-SharnouComMethodContract -ReceiverInterface $iface -MethodName $MethodName -Line $Line -Column $Column
    $contract=$resolved.Contract;$parameters=@($contract.parameters)
    if($CallArguments.Count -ne $parameters.Count){
        Throw-SourceError -Line $Line -Column $Column -Message "COM method '$($contract.contractId)' at vtable slot $($contract.slot) expects $($parameters.Count) argument(s), received $($CallArguments.Count)."
    }
    for($i=0;$i -lt $parameters.Count;$i++){
        $arg=$CallArguments[$i]
        if(-not (Test-SharnouComMethodArgument -Argument $arg -ParameterContract $parameters[$i])){
            Throw-SourceError -Line $arg.Line -Column $arg.Column -Message "Argument $($i+1) of '$($contract.contractId)' at vtable slot $($contract.slot) requires '$($parameters[$i].type)', not '$($arg.Type)'."
        }
    }
    $genericTarget=''
    if([string]$contract.contractId -ceq 'IUnknown.QueryInterface'){
        $iid=[regex]::Match([string]$CallArguments[0].Type,'^RegisteredIID<([A-Za-z_][A-Za-z0-9_]*)>$')
        $out=[regex]::Match([string]$CallArguments[1].Type,'^ComOut<([A-Za-z_][A-Za-z0-9_]*)>$')
        if(-not $iid.Success -or -not $out.Success -or $iid.Groups[1].Value -cne $out.Groups[1].Value){
            Throw-SourceError -Line $Line -Column $Column -Message 'IUnknown.QueryInterface at vtable slot 0 requires matching RegisteredIID<T> and ComOut<T> targets.'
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
        syntax_form=$SyntaxForm;receiver_symbol=[string]$Receiver.Name;receiver_interface=$iface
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
    if($Name -in @('com_out','registered_iid')){
        if(-not $script:Tri02cComAstOnlyEnabled){Throw-SourceError -Line $Token.Line -Column $Token.Column -Message "$Name<T> is restricted to PRE_EMISSION_C1."}
        $target=Read-SharnouComGenericInterfaceArgument -IntrinsicName $Name -Line $Token.Line -Column $Token.Column
        $type=if($Name -ceq 'com_out'){"ComOut<$target>"}else{"RegisteredIID<$target>"}
        $null=Expect-Text -Text '(' -Description "'(' after $Name type argument"
        if($Name -ceq 'com_out'){
            $cell=Parse-Expression;$null=Expect-Text -Text ')' -Description "')' after com_out cell"
            if($cell.Type -cne $type -or $cell.Kind -cne 'Variable'){
                Throw-SourceError -Line $cell.Line -Column $cell.Column -Message "com_out<$target>(cell) requires a direct ComOut<$target> variable; received '$($cell.Type)'."
            }
            $node=New-AstNode -Kind 'ComOutExpression' -Type $type -Operand $cell -Line $Token.Line -Column $Token.Column
            $node | Add-Member -NotePropertyName TargetInterface -NotePropertyValue $target
            $node | Add-Member -NotePropertyName CellSymbolId -NotePropertyValue ([int]$cell.SymbolId)
            $script:ComExpressionRecords.Add([pscustomobject]@{kind='ComOut';target_interface=$target;cell_symbol_id=[int]$cell.SymbolId;line=[int]$Token.Line;column=[int]$Token.Column})
            return $node
        }
        $null=Expect-Text -Text ')' -Description "')' after registered_iid; no arguments are permitted"
        $node=New-AstNode -Kind 'RegisteredIIDExpression' -Type $type -Line $Token.Line -Column $Token.Column
        $node | Add-Member -NotePropertyName TargetInterface -NotePropertyValue $target
        $script:ComExpressionRecords.Add([pscustomobject]@{kind='RegisteredIID';target_interface=$target;line=[int]$Token.Line;column=[int]$Token.Column})
        return $node
    }
    if($Name -ceq 'com_call'){
        if(-not $script:Tri02cComAstOnlyEnabled){Throw-SourceError -Line $Token.Line -Column $Token.Column -Message 'com_call is restricted to PRE_EMISSION_C1.'}
        $null=Expect-Text -Text '(' -Description "'(' after com_call"
        $receiver=Parse-Expression;$null=Expect-Text -Text ',' -Description "',' after com_call receiver"
        $method=Get-CurrentToken
        if($method.Kind -ne 'Identifier'){Throw-SourceError -Line $method.Line -Column $method.Column -Message 'com_call requires a registered method identifier; arbitrary vtable slots and function pointers are prohibited.'}
        $methodName=[string]$method.Text;Move-NextToken|Out-Null
        $arguments=[Collections.Generic.List[object]]::new()
        while(Test-CurrentText ','){Move-NextToken|Out-Null;$arguments.Add((Parse-Expression))}
        $null=Expect-Text -Text ')' -Description "')' after com_call arguments"
        return (New-SharnouComMethodCallNode -Receiver $receiver -MethodName $methodName -CallArguments ($arguments.ToArray()) -SyntaxForm 'com_call' -Line $Token.Line -Column $Token.Column)
    }
    if(Test-CurrentText '.'){
        if(-not $script:Tri02cComAstOnlyEnabled){Throw-SourceError -Line $Token.Line -Column $Token.Column -Message 'Typed COM member calls are restricted to PRE_EMISSION_C1.'}
        $symbol=Find-Variable -Name $Name
        if($null -eq $symbol){Throw-SourceError -Line $Token.Line -Column $Token.Column -Message "COM receiver '$Name' is not a declared variable."}
        $receiver=New-SharnouComVariableNode -Symbol $symbol -Token $Token
        Move-NextToken|Out-Null
        $method=Get-CurrentToken
        if($method.Kind -ne 'Identifier'){Throw-SourceError -Line $method.Line -Column $method.Column -Message 'Expected a registered COM method name after receiver dot.'}
        $methodName=[string]$method.Text;Move-NextToken|Out-Null
        $null=Expect-Text -Text '(' -Description "'(' after COM method name"
        $arguments=[Collections.Generic.List[object]]::new()
        if(-not (Test-CurrentText ')')){
            while($true){$arguments.Add((Parse-Expression));if(Test-CurrentText ','){Move-NextToken|Out-Null;continue};break}
        }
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
) -and $Argument.Kind -in @('Variable','ComOutExpression'))
    }
    if($expected -ceq 'RegisteredIID<T>'){
        return ([regex]::IsMatch($actual,'^RegisteredIID<[A-Za-z_][A-Za-z0-9_]*>
    if($expected -match '^(ComRefArray|NullOnly|NullOnlyArray|NativeStructArrayRef)<([A-Za-z_][A-Za-z0-9_]*)>$'){return ($actual -ceq $expected -and $Argument.Kind -ceq 'Variable')}
    if($expected -match '^NativeStructRef<([A-Za-z_][A-Za-z0-9_]*)>$'){
        $target=[string]$Matches[1]
        if($actual -ceq $expected){return ($Argument.Kind -ceq 'Variable')}
        return ($actual -ceq "NativeStruct<$target>" -and $Argument.Kind -ceq 'Variable' -and [int]$Argument.SymbolId -gt 0)
    }
    if($expected -ceq 'NativeBufferDataRef<U8>'){return (($actual -ceq $expected -or $actual -ceq 'NativeBuffer<U8>') -and $Argument.Kind -ceq 'Variable')}
    if($expected -in @('NativeU32ArrayRef','NativeFloat4Ref')){return ($actual -ceq $expected -and $Argument.Kind -ceq 'Variable')}
    if($expected -match '^(UINT|INT|U64|D3D11_[A-Za-z0-9_]+|DXGI_[A-Za-z0-9_]+)$'){return ($actual -ceq 'Integer')}
    return $false
}

function New-SharnouComVariableNode {
    param([object]$Symbol,[object]$Token)
    $node=New-AstNode -Kind 'Variable' -Type ([string]$Symbol.Type) -Name ([string]$Symbol.Name) -Slot ([int]$Symbol.Slot) -Line $Token.Line -Column $Token.Column
    $node | Add-Member -NotePropertyName SymbolId -NotePropertyValue ([int]$Symbol.SymbolId)
    $node | Add-Member -NotePropertyName OwnerScopeId -NotePropertyValue ([int]$Symbol.OwnerScopeId)
    $node | Add-Member -NotePropertyName OwnerFunctionId -NotePropertyValue ([string]$Symbol.OwnerFunctionId)
    return $node
}

function New-SharnouComMethodCallNode {
    param([object]$Receiver,[string]$MethodName,[object[]]$CallArguments,[string]$SyntaxForm,[int]$Line=1,[int]$Column=1)
    if(-not $script:Tri02cComAstOnlyEnabled){Throw-SourceError -Line $Line -Column $Column -Message 'COM method-call syntax is restricted to PRE_EMISSION_C1.'}
    $rm=[regex]::Match([string]$Receiver.Type,'^ComRef<([A-Za-z_][A-Za-z0-9_]*)>$')
    if(-not $rm.Success -or $Receiver.Kind -cne 'Variable'){
        Throw-SourceError -Line $Receiver.Line -Column $Receiver.Column -Message "COM receiver must be a direct ComRef<T> variable; received '$($Receiver.Type)'."
    }
    $iface=[string]$rm.Groups[1].Value
    $resolved=Resolve-SharnouComMethodContract -ReceiverInterface $iface -MethodName $MethodName -Line $Line -Column $Column
    $contract=$resolved.Contract;$parameters=@($contract.parameters)
    if($CallArguments.Count -ne $parameters.Count){
        Throw-SourceError -Line $Line -Column $Column -Message "COM method '$($contract.contractId)' at vtable slot $($contract.slot) expects $($parameters.Count) argument(s), received $($CallArguments.Count)."
    }
    for($i=0;$i -lt $parameters.Count;$i++){
        $arg=$CallArguments[$i]
        if(-not (Test-SharnouComMethodArgument -Argument $arg -ParameterContract $parameters[$i])){
            Throw-SourceError -Line $arg.Line -Column $arg.Column -Message "Argument $($i+1) of '$($contract.contractId)' at vtable slot $($contract.slot) requires '$($parameters[$i].type)', not '$($arg.Type)'."
        }
    }
    $genericTarget=''
    if([string]$contract.contractId -ceq 'IUnknown.QueryInterface'){
        $iid=[regex]::Match([string]$CallArguments[0].Type,'^RegisteredIID<([A-Za-z_][A-Za-z0-9_]*)>$')
        $out=[regex]::Match([string]$CallArguments[1].Type,'^ComOut<([A-Za-z_][A-Za-z0-9_]*)>$')
        if(-not $iid.Success -or -not $out.Success -or $iid.Groups[1].Value -cne $out.Groups[1].Value){
            Throw-SourceError -Line $Line -Column $Column -Message 'IUnknown.QueryInterface at vtable slot 0 requires matching RegisteredIID<T> and ComOut<T> targets.'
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
        syntax_form=$SyntaxForm;receiver_symbol=[string]$Receiver.Name;receiver_interface=$iface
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
    if($Name -in @('com_out','registered_iid')){
        if(-not $script:Tri02cComAstOnlyEnabled){Throw-SourceError -Line $Token.Line -Column $Token.Column -Message "$Name<T> is restricted to PRE_EMISSION_C1."}
        $target=Read-SharnouComGenericInterfaceArgument -IntrinsicName $Name -Line $Token.Line -Column $Token.Column
        $type=if($Name -ceq 'com_out'){"ComOut<$target>"}else{"RegisteredIID<$target>"}
        $null=Expect-Text -Text '(' -Description "'(' after $Name type argument"
        if($Name -ceq 'com_out'){
            $cell=Parse-Expression;$null=Expect-Text -Text ')' -Description "')' after com_out cell"
            if($cell.Type -cne $type -or $cell.Kind -cne 'Variable'){
                Throw-SourceError -Line $cell.Line -Column $cell.Column -Message "com_out<$target>(cell) requires a direct ComOut<$target> variable; received '$($cell.Type)'."
            }
            $node=New-AstNode -Kind 'ComOutExpression' -Type $type -Operand $cell -Line $Token.Line -Column $Token.Column
            $node | Add-Member -NotePropertyName TargetInterface -NotePropertyValue $target
            $node | Add-Member -NotePropertyName CellSymbolId -NotePropertyValue ([int]$cell.SymbolId)
            $script:ComExpressionRecords.Add([pscustomobject]@{kind='ComOut';target_interface=$target;cell_symbol_id=[int]$cell.SymbolId;line=[int]$Token.Line;column=[int]$Token.Column})
            return $node
        }
        $null=Expect-Text -Text ')' -Description "')' after registered_iid; no arguments are permitted"
        $node=New-AstNode -Kind 'RegisteredIIDExpression' -Type $type -Line $Token.Line -Column $Token.Column
        $node | Add-Member -NotePropertyName TargetInterface -NotePropertyValue $target
        $script:ComExpressionRecords.Add([pscustomobject]@{kind='RegisteredIID';target_interface=$target;line=[int]$Token.Line;column=[int]$Token.Column})
        return $node
    }
    if($Name -ceq 'com_call'){
        if(-not $script:Tri02cComAstOnlyEnabled){Throw-SourceError -Line $Token.Line -Column $Token.Column -Message 'com_call is restricted to PRE_EMISSION_C1.'}
        $null=Expect-Text -Text '(' -Description "'(' after com_call"
        $receiver=Parse-Expression;$null=Expect-Text -Text ',' -Description "',' after com_call receiver"
        $method=Get-CurrentToken
        if($method.Kind -ne 'Identifier'){Throw-SourceError -Line $method.Line -Column $method.Column -Message 'com_call requires a registered method identifier; arbitrary vtable slots and function pointers are prohibited.'}
        $methodName=[string]$method.Text;Move-NextToken|Out-Null
        $arguments=[Collections.Generic.List[object]]::new()
        while(Test-CurrentText ','){Move-NextToken|Out-Null;$arguments.Add((Parse-Expression))}
        $null=Expect-Text -Text ')' -Description "')' after com_call arguments"
        return (New-SharnouComMethodCallNode -Receiver $receiver -MethodName $methodName -CallArguments ($arguments.ToArray()) -SyntaxForm 'com_call' -Line $Token.Line -Column $Token.Column)
    }
    if(Test-CurrentText '.'){
        if(-not $script:Tri02cComAstOnlyEnabled){Throw-SourceError -Line $Token.Line -Column $Token.Column -Message 'Typed COM member calls are restricted to PRE_EMISSION_C1.'}
        $symbol=Find-Variable -Name $Name
        if($null -eq $symbol){Throw-SourceError -Line $Token.Line -Column $Token.Column -Message "COM receiver '$Name' is not a declared variable."}
        $receiver=New-SharnouComVariableNode -Symbol $symbol -Token $Token
        Move-NextToken|Out-Null
        $method=Get-CurrentToken
        if($method.Kind -ne 'Identifier'){Throw-SourceError -Line $method.Line -Column $method.Column -Message 'Expected a registered COM method name after receiver dot.'}
        $methodName=[string]$method.Text;Move-NextToken|Out-Null
        $null=Expect-Text -Text '(' -Description "'(' after COM method name"
        $arguments=[Collections.Generic.List[object]]::new()
        if(-not (Test-CurrentText ')')){
            while($true){$arguments.Add((Parse-Expression));if(Test-CurrentText ','){Move-NextToken|Out-Null;continue};break}
        }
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
) -and $Argument.Kind -in @('Variable','RegisteredIIDExpression'))
    }
    if($expected -match '^ComOut<([A-Za-z_][A-Za-z0-9_]*)>
    if($expected -match '^(ComRefArray|NullOnly|NullOnlyArray|NativeStructArrayRef)<([A-Za-z_][A-Za-z0-9_]*)>$'){return ($actual -ceq $expected -and $Argument.Kind -ceq 'Variable')}
    if($expected -match '^NativeStructRef<([A-Za-z_][A-Za-z0-9_]*)>$'){
        $target=[string]$Matches[1]
        if($actual -ceq $expected){return ($Argument.Kind -ceq 'Variable')}
        return ($actual -ceq "NativeStruct<$target>" -and $Argument.Kind -ceq 'Variable' -and [int]$Argument.SymbolId -gt 0)
    }
    if($expected -ceq 'NativeBufferDataRef<U8>'){return (($actual -ceq $expected -or $actual -ceq 'NativeBuffer<U8>') -and $Argument.Kind -ceq 'Variable')}
    if($expected -in @('NativeU32ArrayRef','NativeFloat4Ref')){return ($actual -ceq $expected -and $Argument.Kind -ceq 'Variable')}
    if($expected -match '^(UINT|INT|U64|D3D11_[A-Za-z0-9_]+|DXGI_[A-Za-z0-9_]+)$'){return ($actual -ceq 'Integer')}
    return $false
}

function New-SharnouComVariableNode {
    param([object]$Symbol,[object]$Token)
    $node=New-AstNode -Kind 'Variable' -Type ([string]$Symbol.Type) -Name ([string]$Symbol.Name) -Slot ([int]$Symbol.Slot) -Line $Token.Line -Column $Token.Column
    $node | Add-Member -NotePropertyName SymbolId -NotePropertyValue ([int]$Symbol.SymbolId)
    $node | Add-Member -NotePropertyName OwnerScopeId -NotePropertyValue ([int]$Symbol.OwnerScopeId)
    $node | Add-Member -NotePropertyName OwnerFunctionId -NotePropertyValue ([string]$Symbol.OwnerFunctionId)
    return $node
}

function New-SharnouComMethodCallNode {
    param([object]$Receiver,[string]$MethodName,[object[]]$CallArguments,[string]$SyntaxForm,[int]$Line=1,[int]$Column=1)
    if(-not $script:Tri02cComAstOnlyEnabled){Throw-SourceError -Line $Line -Column $Column -Message 'COM method-call syntax is restricted to PRE_EMISSION_C1.'}
    $rm=[regex]::Match([string]$Receiver.Type,'^ComRef<([A-Za-z_][A-Za-z0-9_]*)>$')
    if(-not $rm.Success -or $Receiver.Kind -cne 'Variable'){
        Throw-SourceError -Line $Receiver.Line -Column $Receiver.Column -Message "COM receiver must be a direct ComRef<T> variable; received '$($Receiver.Type)'."
    }
    $iface=[string]$rm.Groups[1].Value
    $resolved=Resolve-SharnouComMethodContract -ReceiverInterface $iface -MethodName $MethodName -Line $Line -Column $Column
    $contract=$resolved.Contract;$parameters=@($contract.parameters)
    if($CallArguments.Count -ne $parameters.Count){
        Throw-SourceError -Line $Line -Column $Column -Message "COM method '$($contract.contractId)' at vtable slot $($contract.slot) expects $($parameters.Count) argument(s), received $($CallArguments.Count)."
    }
    for($i=0;$i -lt $parameters.Count;$i++){
        $arg=$CallArguments[$i]
        if(-not (Test-SharnouComMethodArgument -Argument $arg -ParameterContract $parameters[$i])){
            Throw-SourceError -Line $arg.Line -Column $arg.Column -Message "Argument $($i+1) of '$($contract.contractId)' at vtable slot $($contract.slot) requires '$($parameters[$i].type)', not '$($arg.Type)'."
        }
    }
    $genericTarget=''
    if([string]$contract.contractId -ceq 'IUnknown.QueryInterface'){
        $iid=[regex]::Match([string]$CallArguments[0].Type,'^RegisteredIID<([A-Za-z_][A-Za-z0-9_]*)>$')
        $out=[regex]::Match([string]$CallArguments[1].Type,'^ComOut<([A-Za-z_][A-Za-z0-9_]*)>$')
        if(-not $iid.Success -or -not $out.Success -or $iid.Groups[1].Value -cne $out.Groups[1].Value){
            Throw-SourceError -Line $Line -Column $Column -Message 'IUnknown.QueryInterface at vtable slot 0 requires matching RegisteredIID<T> and ComOut<T> targets.'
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
        syntax_form=$SyntaxForm;receiver_symbol=[string]$Receiver.Name;receiver_interface=$iface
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
    if($Name -in @('com_out','registered_iid')){
        if(-not $script:Tri02cComAstOnlyEnabled){Throw-SourceError -Line $Token.Line -Column $Token.Column -Message "$Name<T> is restricted to PRE_EMISSION_C1."}
        $target=Read-SharnouComGenericInterfaceArgument -IntrinsicName $Name -Line $Token.Line -Column $Token.Column
        $type=if($Name -ceq 'com_out'){"ComOut<$target>"}else{"RegisteredIID<$target>"}
        $null=Expect-Text -Text '(' -Description "'(' after $Name type argument"
        if($Name -ceq 'com_out'){
            $cell=Parse-Expression;$null=Expect-Text -Text ')' -Description "')' after com_out cell"
            if($cell.Type -cne $type -or $cell.Kind -cne 'Variable'){
                Throw-SourceError -Line $cell.Line -Column $cell.Column -Message "com_out<$target>(cell) requires a direct ComOut<$target> variable; received '$($cell.Type)'."
            }
            $node=New-AstNode -Kind 'ComOutExpression' -Type $type -Operand $cell -Line $Token.Line -Column $Token.Column
            $node | Add-Member -NotePropertyName TargetInterface -NotePropertyValue $target
            $node | Add-Member -NotePropertyName CellSymbolId -NotePropertyValue ([int]$cell.SymbolId)
            $script:ComExpressionRecords.Add([pscustomobject]@{kind='ComOut';target_interface=$target;cell_symbol_id=[int]$cell.SymbolId;line=[int]$Token.Line;column=[int]$Token.Column})
            return $node
        }
        $null=Expect-Text -Text ')' -Description "')' after registered_iid; no arguments are permitted"
        $node=New-AstNode -Kind 'RegisteredIIDExpression' -Type $type -Line $Token.Line -Column $Token.Column
        $node | Add-Member -NotePropertyName TargetInterface -NotePropertyValue $target
        $script:ComExpressionRecords.Add([pscustomobject]@{kind='RegisteredIID';target_interface=$target;line=[int]$Token.Line;column=[int]$Token.Column})
        return $node
    }
    if($Name -ceq 'com_call'){
        if(-not $script:Tri02cComAstOnlyEnabled){Throw-SourceError -Line $Token.Line -Column $Token.Column -Message 'com_call is restricted to PRE_EMISSION_C1.'}
        $null=Expect-Text -Text '(' -Description "'(' after com_call"
        $receiver=Parse-Expression;$null=Expect-Text -Text ',' -Description "',' after com_call receiver"
        $method=Get-CurrentToken
        if($method.Kind -ne 'Identifier'){Throw-SourceError -Line $method.Line -Column $method.Column -Message 'com_call requires a registered method identifier; arbitrary vtable slots and function pointers are prohibited.'}
        $methodName=[string]$method.Text;Move-NextToken|Out-Null
        $arguments=[Collections.Generic.List[object]]::new()
        while(Test-CurrentText ','){Move-NextToken|Out-Null;$arguments.Add((Parse-Expression))}
        $null=Expect-Text -Text ')' -Description "')' after com_call arguments"
        return (New-SharnouComMethodCallNode -Receiver $receiver -MethodName $methodName -CallArguments ($arguments.ToArray()) -SyntaxForm 'com_call' -Line $Token.Line -Column $Token.Column)
    }
    if(Test-CurrentText '.'){
        if(-not $script:Tri02cComAstOnlyEnabled){Throw-SourceError -Line $Token.Line -Column $Token.Column -Message 'Typed COM member calls are restricted to PRE_EMISSION_C1.'}
        $symbol=Find-Variable -Name $Name
        if($null -eq $symbol){Throw-SourceError -Line $Token.Line -Column $Token.Column -Message "COM receiver '$Name' is not a declared variable."}
        $receiver=New-SharnouComVariableNode -Symbol $symbol -Token $Token
        Move-NextToken|Out-Null
        $method=Get-CurrentToken
        if($method.Kind -ne 'Identifier'){Throw-SourceError -Line $method.Line -Column $method.Column -Message 'Expected a registered COM method name after receiver dot.'}
        $methodName=[string]$method.Text;Move-NextToken|Out-Null
        $null=Expect-Text -Text '(' -Description "'(' after COM method name"
        $arguments=[Collections.Generic.List[object]]::new()
        if(-not (Test-CurrentText ')')){
            while($true){$arguments.Add((Parse-Expression));if(Test-CurrentText ','){Move-NextToken|Out-Null;continue};break}
        }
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
){return ($actual -ceq $expected -and $Argument.Kind -in @('Variable','ComOutExpression'))}
    if($expected -match '^RegisteredIID<([A-Za-z_][A-Za-z0-9_]*)>
    if($expected -match '^(ComRefArray|NullOnly|NullOnlyArray|NativeStructArrayRef)<([A-Za-z_][A-Za-z0-9_]*)>$'){return ($actual -ceq $expected -and $Argument.Kind -ceq 'Variable')}
    if($expected -match '^NativeStructRef<([A-Za-z_][A-Za-z0-9_]*)>$'){
        $target=[string]$Matches[1]
        if($actual -ceq $expected){return ($Argument.Kind -ceq 'Variable')}
        return ($actual -ceq "NativeStruct<$target>" -and $Argument.Kind -ceq 'Variable' -and [int]$Argument.SymbolId -gt 0)
    }
    if($expected -ceq 'NativeBufferDataRef<U8>'){return (($actual -ceq $expected -or $actual -ceq 'NativeBuffer<U8>') -and $Argument.Kind -ceq 'Variable')}
    if($expected -in @('NativeU32ArrayRef','NativeFloat4Ref')){return ($actual -ceq $expected -and $Argument.Kind -ceq 'Variable')}
    if($expected -match '^(UINT|INT|U64|D3D11_[A-Za-z0-9_]+|DXGI_[A-Za-z0-9_]+)$'){return ($actual -ceq 'Integer')}
    return $false
}

function New-SharnouComVariableNode {
    param([object]$Symbol,[object]$Token)
    $node=New-AstNode -Kind 'Variable' -Type ([string]$Symbol.Type) -Name ([string]$Symbol.Name) -Slot ([int]$Symbol.Slot) -Line $Token.Line -Column $Token.Column
    $node | Add-Member -NotePropertyName SymbolId -NotePropertyValue ([int]$Symbol.SymbolId)
    $node | Add-Member -NotePropertyName OwnerScopeId -NotePropertyValue ([int]$Symbol.OwnerScopeId)
    $node | Add-Member -NotePropertyName OwnerFunctionId -NotePropertyValue ([string]$Symbol.OwnerFunctionId)
    return $node
}

function New-SharnouComMethodCallNode {
    param([object]$Receiver,[string]$MethodName,[object[]]$CallArguments,[string]$SyntaxForm,[int]$Line=1,[int]$Column=1)
    if(-not $script:Tri02cComAstOnlyEnabled){Throw-SourceError -Line $Line -Column $Column -Message 'COM method-call syntax is restricted to PRE_EMISSION_C1.'}
    $rm=[regex]::Match([string]$Receiver.Type,'^ComRef<([A-Za-z_][A-Za-z0-9_]*)>$')
    if(-not $rm.Success -or $Receiver.Kind -cne 'Variable'){
        Throw-SourceError -Line $Receiver.Line -Column $Receiver.Column -Message "COM receiver must be a direct ComRef<T> variable; received '$($Receiver.Type)'."
    }
    $iface=[string]$rm.Groups[1].Value
    $resolved=Resolve-SharnouComMethodContract -ReceiverInterface $iface -MethodName $MethodName -Line $Line -Column $Column
    $contract=$resolved.Contract;$parameters=@($contract.parameters)
    if($CallArguments.Count -ne $parameters.Count){
        Throw-SourceError -Line $Line -Column $Column -Message "COM method '$($contract.contractId)' at vtable slot $($contract.slot) expects $($parameters.Count) argument(s), received $($CallArguments.Count)."
    }
    for($i=0;$i -lt $parameters.Count;$i++){
        $arg=$CallArguments[$i]
        if(-not (Test-SharnouComMethodArgument -Argument $arg -ParameterContract $parameters[$i])){
            Throw-SourceError -Line $arg.Line -Column $arg.Column -Message "Argument $($i+1) of '$($contract.contractId)' at vtable slot $($contract.slot) requires '$($parameters[$i].type)', not '$($arg.Type)'."
        }
    }
    $genericTarget=''
    if([string]$contract.contractId -ceq 'IUnknown.QueryInterface'){
        $iid=[regex]::Match([string]$CallArguments[0].Type,'^RegisteredIID<([A-Za-z_][A-Za-z0-9_]*)>$')
        $out=[regex]::Match([string]$CallArguments[1].Type,'^ComOut<([A-Za-z_][A-Za-z0-9_]*)>$')
        if(-not $iid.Success -or -not $out.Success -or $iid.Groups[1].Value -cne $out.Groups[1].Value){
            Throw-SourceError -Line $Line -Column $Column -Message 'IUnknown.QueryInterface at vtable slot 0 requires matching RegisteredIID<T> and ComOut<T> targets.'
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
        syntax_form=$SyntaxForm;receiver_symbol=[string]$Receiver.Name;receiver_interface=$iface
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
    if($Name -in @('com_out','registered_iid')){
        if(-not $script:Tri02cComAstOnlyEnabled){Throw-SourceError -Line $Token.Line -Column $Token.Column -Message "$Name<T> is restricted to PRE_EMISSION_C1."}
        $target=Read-SharnouComGenericInterfaceArgument -IntrinsicName $Name -Line $Token.Line -Column $Token.Column
        $type=if($Name -ceq 'com_out'){"ComOut<$target>"}else{"RegisteredIID<$target>"}
        $null=Expect-Text -Text '(' -Description "'(' after $Name type argument"
        if($Name -ceq 'com_out'){
            $cell=Parse-Expression;$null=Expect-Text -Text ')' -Description "')' after com_out cell"
            if($cell.Type -cne $type -or $cell.Kind -cne 'Variable'){
                Throw-SourceError -Line $cell.Line -Column $cell.Column -Message "com_out<$target>(cell) requires a direct ComOut<$target> variable; received '$($cell.Type)'."
            }
            $node=New-AstNode -Kind 'ComOutExpression' -Type $type -Operand $cell -Line $Token.Line -Column $Token.Column
            $node | Add-Member -NotePropertyName TargetInterface -NotePropertyValue $target
            $node | Add-Member -NotePropertyName CellSymbolId -NotePropertyValue ([int]$cell.SymbolId)
            $script:ComExpressionRecords.Add([pscustomobject]@{kind='ComOut';target_interface=$target;cell_symbol_id=[int]$cell.SymbolId;line=[int]$Token.Line;column=[int]$Token.Column})
            return $node
        }
        $null=Expect-Text -Text ')' -Description "')' after registered_iid; no arguments are permitted"
        $node=New-AstNode -Kind 'RegisteredIIDExpression' -Type $type -Line $Token.Line -Column $Token.Column
        $node | Add-Member -NotePropertyName TargetInterface -NotePropertyValue $target
        $script:ComExpressionRecords.Add([pscustomobject]@{kind='RegisteredIID';target_interface=$target;line=[int]$Token.Line;column=[int]$Token.Column})
        return $node
    }
    if($Name -ceq 'com_call'){
        if(-not $script:Tri02cComAstOnlyEnabled){Throw-SourceError -Line $Token.Line -Column $Token.Column -Message 'com_call is restricted to PRE_EMISSION_C1.'}
        $null=Expect-Text -Text '(' -Description "'(' after com_call"
        $receiver=Parse-Expression;$null=Expect-Text -Text ',' -Description "',' after com_call receiver"
        $method=Get-CurrentToken
        if($method.Kind -ne 'Identifier'){Throw-SourceError -Line $method.Line -Column $method.Column -Message 'com_call requires a registered method identifier; arbitrary vtable slots and function pointers are prohibited.'}
        $methodName=[string]$method.Text;Move-NextToken|Out-Null
        $arguments=[Collections.Generic.List[object]]::new()
        while(Test-CurrentText ','){Move-NextToken|Out-Null;$arguments.Add((Parse-Expression))}
        $null=Expect-Text -Text ')' -Description "')' after com_call arguments"
        return (New-SharnouComMethodCallNode -Receiver $receiver -MethodName $methodName -CallArguments ($arguments.ToArray()) -SyntaxForm 'com_call' -Line $Token.Line -Column $Token.Column)
    }
    if(Test-CurrentText '.'){
        if(-not $script:Tri02cComAstOnlyEnabled){Throw-SourceError -Line $Token.Line -Column $Token.Column -Message 'Typed COM member calls are restricted to PRE_EMISSION_C1.'}
        $symbol=Find-Variable -Name $Name
        if($null -eq $symbol){Throw-SourceError -Line $Token.Line -Column $Token.Column -Message "COM receiver '$Name' is not a declared variable."}
        $receiver=New-SharnouComVariableNode -Symbol $symbol -Token $Token
        Move-NextToken|Out-Null
        $method=Get-CurrentToken
        if($method.Kind -ne 'Identifier'){Throw-SourceError -Line $method.Line -Column $method.Column -Message 'Expected a registered COM method name after receiver dot.'}
        $methodName=[string]$method.Text;Move-NextToken|Out-Null
        $null=Expect-Text -Text '(' -Description "'(' after COM method name"
        $arguments=[Collections.Generic.List[object]]::new()
        if(-not (Test-CurrentText ')')){
            while($true){$arguments.Add((Parse-Expression));if(Test-CurrentText ','){Move-NextToken|Out-Null;continue};break}
        }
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
){return ($actual -ceq $expected -and $Argument.Kind -in @('Variable','RegisteredIIDExpression'))}
    if($expected -match '^(ComRefArray|NullOnly|NullOnlyArray|NativeStructArrayRef)<([A-Za-z_][A-Za-z0-9_]*)>$'){return ($actual -ceq $expected -and $Argument.Kind -ceq 'Variable')}
    if($expected -match '^NativeStructRef<([A-Za-z_][A-Za-z0-9_]*)>$'){
        $target=[string]$Matches[1]
        if($actual -ceq $expected){return ($Argument.Kind -ceq 'Variable')}
        return ($actual -ceq "NativeStruct<$target>" -and $Argument.Kind -ceq 'Variable' -and [int]$Argument.SymbolId -gt 0)
    }
    if($expected -ceq 'NativeBufferDataRef<U8>'){return (($actual -ceq $expected -or $actual -ceq 'NativeBuffer<U8>') -and $Argument.Kind -ceq 'Variable')}
    if($expected -in @('NativeU32ArrayRef','NativeFloat4Ref')){return ($actual -ceq $expected -and $Argument.Kind -ceq 'Variable')}
    if($expected -match '^(UINT|INT|U64|D3D11_[A-Za-z0-9_]+|DXGI_[A-Za-z0-9_]+)$'){return ($actual -ceq 'Integer')}
    return $false
}

function New-SharnouComVariableNode {
    param([object]$Symbol,[object]$Token)
    $node=New-AstNode -Kind 'Variable' -Type ([string]$Symbol.Type) -Name ([string]$Symbol.Name) -Slot ([int]$Symbol.Slot) -Line $Token.Line -Column $Token.Column
    $node | Add-Member -NotePropertyName SymbolId -NotePropertyValue ([int]$Symbol.SymbolId)
    $node | Add-Member -NotePropertyName OwnerScopeId -NotePropertyValue ([int]$Symbol.OwnerScopeId)
    $node | Add-Member -NotePropertyName OwnerFunctionId -NotePropertyValue ([string]$Symbol.OwnerFunctionId)
    return $node
}

function New-SharnouComMethodCallNode {
    param([object]$Receiver,[string]$MethodName,[object[]]$CallArguments,[string]$SyntaxForm,[int]$Line=1,[int]$Column=1)
    if(-not $script:Tri02cComAstOnlyEnabled){Throw-SourceError -Line $Line -Column $Column -Message 'COM method-call syntax is restricted to PRE_EMISSION_C1.'}
    $rm=[regex]::Match([string]$Receiver.Type,'^ComRef<([A-Za-z_][A-Za-z0-9_]*)>$')
    if(-not $rm.Success -or $Receiver.Kind -cne 'Variable'){
        Throw-SourceError -Line $Receiver.Line -Column $Receiver.Column -Message "COM receiver must be a direct ComRef<T> variable; received '$($Receiver.Type)'."
    }
    $iface=[string]$rm.Groups[1].Value
    $resolved=Resolve-SharnouComMethodContract -ReceiverInterface $iface -MethodName $MethodName -Line $Line -Column $Column
    $contract=$resolved.Contract;$parameters=@($contract.parameters)
    if($CallArguments.Count -ne $parameters.Count){
        Throw-SourceError -Line $Line -Column $Column -Message "COM method '$($contract.contractId)' at vtable slot $($contract.slot) expects $($parameters.Count) argument(s), received $($CallArguments.Count)."
    }
    for($i=0;$i -lt $parameters.Count;$i++){
        $arg=$CallArguments[$i]
        if(-not (Test-SharnouComMethodArgument -Argument $arg -ParameterContract $parameters[$i])){
            Throw-SourceError -Line $arg.Line -Column $arg.Column -Message "Argument $($i+1) of '$($contract.contractId)' at vtable slot $($contract.slot) requires '$($parameters[$i].type)', not '$($arg.Type)'."
        }
    }
    $genericTarget=''
    if([string]$contract.contractId -ceq 'IUnknown.QueryInterface'){
        $iid=[regex]::Match([string]$CallArguments[0].Type,'^RegisteredIID<([A-Za-z_][A-Za-z0-9_]*)>$')
        $out=[regex]::Match([string]$CallArguments[1].Type,'^ComOut<([A-Za-z_][A-Za-z0-9_]*)>$')
        if(-not $iid.Success -or -not $out.Success -or $iid.Groups[1].Value -cne $out.Groups[1].Value){
            Throw-SourceError -Line $Line -Column $Column -Message 'IUnknown.QueryInterface at vtable slot 0 requires matching RegisteredIID<T> and ComOut<T> targets.'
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
        syntax_form=$SyntaxForm;receiver_symbol=[string]$Receiver.Name;receiver_interface=$iface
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
    if($Name -in @('com_out','registered_iid')){
        if(-not $script:Tri02cComAstOnlyEnabled){Throw-SourceError -Line $Token.Line -Column $Token.Column -Message "$Name<T> is restricted to PRE_EMISSION_C1."}
        $target=Read-SharnouComGenericInterfaceArgument -IntrinsicName $Name -Line $Token.Line -Column $Token.Column
        $type=if($Name -ceq 'com_out'){"ComOut<$target>"}else{"RegisteredIID<$target>"}
        $null=Expect-Text -Text '(' -Description "'(' after $Name type argument"
        if($Name -ceq 'com_out'){
            $cell=Parse-Expression;$null=Expect-Text -Text ')' -Description "')' after com_out cell"
            if($cell.Type -cne $type -or $cell.Kind -cne 'Variable'){
                Throw-SourceError -Line $cell.Line -Column $cell.Column -Message "com_out<$target>(cell) requires a direct ComOut<$target> variable; received '$($cell.Type)'."
            }
            $node=New-AstNode -Kind 'ComOutExpression' -Type $type -Operand $cell -Line $Token.Line -Column $Token.Column
            $node | Add-Member -NotePropertyName TargetInterface -NotePropertyValue $target
            $node | Add-Member -NotePropertyName CellSymbolId -NotePropertyValue ([int]$cell.SymbolId)
            $script:ComExpressionRecords.Add([pscustomobject]@{kind='ComOut';target_interface=$target;cell_symbol_id=[int]$cell.SymbolId;line=[int]$Token.Line;column=[int]$Token.Column})
            return $node
        }
        $null=Expect-Text -Text ')' -Description "')' after registered_iid; no arguments are permitted"
        $node=New-AstNode -Kind 'RegisteredIIDExpression' -Type $type -Line $Token.Line -Column $Token.Column
        $node | Add-Member -NotePropertyName TargetInterface -NotePropertyValue $target
        $script:ComExpressionRecords.Add([pscustomobject]@{kind='RegisteredIID';target_interface=$target;line=[int]$Token.Line;column=[int]$Token.Column})
        return $node
    }
    if($Name -ceq 'com_call'){
        if(-not $script:Tri02cComAstOnlyEnabled){Throw-SourceError -Line $Token.Line -Column $Token.Column -Message 'com_call is restricted to PRE_EMISSION_C1.'}
        $null=Expect-Text -Text '(' -Description "'(' after com_call"
        $receiver=Parse-Expression;$null=Expect-Text -Text ',' -Description "',' after com_call receiver"
        $method=Get-CurrentToken
        if($method.Kind -ne 'Identifier'){Throw-SourceError -Line $method.Line -Column $method.Column -Message 'com_call requires a registered method identifier; arbitrary vtable slots and function pointers are prohibited.'}
        $methodName=[string]$method.Text;Move-NextToken|Out-Null
        $arguments=[Collections.Generic.List[object]]::new()
        while(Test-CurrentText ','){Move-NextToken|Out-Null;$arguments.Add((Parse-Expression))}
        $null=Expect-Text -Text ')' -Description "')' after com_call arguments"
        return (New-SharnouComMethodCallNode -Receiver $receiver -MethodName $methodName -CallArguments ($arguments.ToArray()) -SyntaxForm 'com_call' -Line $Token.Line -Column $Token.Column)
    }
    if(Test-CurrentText '.'){
        if(-not $script:Tri02cComAstOnlyEnabled){Throw-SourceError -Line $Token.Line -Column $Token.Column -Message 'Typed COM member calls are restricted to PRE_EMISSION_C1.'}
        $symbol=Find-Variable -Name $Name
        if($null -eq $symbol){Throw-SourceError -Line $Token.Line -Column $Token.Column -Message "COM receiver '$Name' is not a declared variable."}
        $receiver=New-SharnouComVariableNode -Symbol $symbol -Token $Token
        Move-NextToken|Out-Null
        $method=Get-CurrentToken
        if($method.Kind -ne 'Identifier'){Throw-SourceError -Line $method.Line -Column $method.Column -Message 'Expected a registered COM method name after receiver dot.'}
        $methodName=[string]$method.Text;Move-NextToken|Out-Null
        $null=Expect-Text -Text '(' -Description "'(' after COM method name"
        $arguments=[Collections.Generic.List[object]]::new()
        if(-not (Test-CurrentText ')')){
            while($true){$arguments.Add((Parse-Expression));if(Test-CurrentText ','){Move-NextToken|Out-Null;continue};break}
        }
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
