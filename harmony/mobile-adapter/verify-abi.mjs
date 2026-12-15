import { readdirSync } from 'node:fs'
import { dirname, resolve, sep } from 'node:path'
import ts from 'typescript-api'

const here = import.meta.dirname
const root = resolve(here, '../..')
const mobileTsPath = resolve(here, 'mobile.ts')
const tsconfigPath = resolve(here, 'tsconfig.json')
const etsMobileDir = resolve(root, 'harmony/entry/src/main/ets/mobile')
const barrelDtsPath = resolve(etsMobileDir, 'orca-mobile.d.ts')

const INHERITED_ERROR_PROPS = new Set(['name', 'message', 'stack', 'cause'])

function loadAdapterProgram() {
  const configResult = ts.readConfigFile(tsconfigPath, ts.sys.readFile)
  if (configResult.error) {
    throw new Error(ts.formatDiagnostic(configResult.error, ts.createCompilerHost({})))
  }
  const parsed = ts.parseJsonConfigFileContent(configResult.config, ts.sys, dirname(tsconfigPath))
  const program = ts.createProgram(parsed.fileNames, parsed.options)
  const checker = program.getTypeChecker()
  const sf = program.getSourceFile(mobileTsPath)
  if (!sf) {
    throw new Error(`Missing source file: ${mobileTsPath}`)
  }
  const modSymbol = checker.getSymbolAtLocation(sf)
  if (!modSymbol) {
    throw new Error(`Could not resolve module symbol for ${mobileTsPath}`)
  }
  const exportsMap = new Map(checker.getExportsOfModule(modSymbol).map((sym) => [sym.name, sym]))
  return { program, checker, sf, exportsMap }
}

function loadDtsProgram() {
  const dtsFiles = readdirSync(etsMobileDir)
    .filter((name) => name.startsWith('orca-mobile') && name.endsWith('.d.ts'))
    .sort()
    .map((name) => resolve(etsMobileDir, name))

  const opts = {
    target: ts.ScriptTarget.ES2022,
    module: ts.ModuleKind.ESNext,
    moduleResolution: ts.ModuleResolutionKind.Bundler,
    strict: true,
    skipLibCheck: true
  }
  const program = ts.createProgram(dtsFiles, opts)
  const checker = program.getTypeChecker()
  const barrelSf = program.getSourceFile(barrelDtsPath)
  if (!barrelSf) {
    throw new Error(`Missing barrel declaration file: ${barrelDtsPath}`)
  }
  const modSymbol = checker.getSymbolAtLocation(barrelSf)
  if (!modSymbol) {
    throw new Error(`Could not resolve module symbol for ${barrelDtsPath}`)
  }
  const exportsMap = new Map(checker.getExportsOfModule(modSymbol).map((sym) => [sym.name, sym]))
  return { program, checker, barrelSf, dtsFiles, exportsMap }
}

function isValueSymbol(checker, sym) {
  const resolved = sym.flags & ts.SymbolFlags.Alias ? checker.getAliasedSymbol(sym) : sym
  return (resolved.flags & ts.SymbolFlags.Value) !== 0
}

function isPrivateOrProtected(sym) {
  const decl = sym.valueDeclaration ?? sym.declarations?.[0]
  if (!decl) {
    return false
  }
  const mods = ts.canHaveModifiers(decl) ? ts.getModifiers(decl) : undefined
  return Boolean(
    mods?.some(
      (mod) =>
        mod.kind === ts.SyntaxKind.PrivateKeyword || mod.kind === ts.SyntaxKind.ProtectedKeyword
    )
  )
}

function isPromiseType(checker, type) {
  return checker.typeToString(type).startsWith('Promise<')
}

function checkNoAnyOrUnknownInDts(sf, errors) {
  function visit(node) {
    if (node.kind === ts.SyntaxKind.AnyKeyword || node.kind === ts.SyntaxKind.UnknownKeyword) {
      const { line, character } = sf.getLineAndCharacterOfPosition(node.getStart(sf))
      const token = node.kind === ts.SyntaxKind.AnyKeyword ? 'any' : 'unknown'
      errors.push(
        `${sf.fileName}:${line + 1}:${character + 1}: forbidden '${token}' in ArkTS .d.ts`
      )
    }
    ts.forEachChild(node, visit)
  }
  visit(sf)
}

function checkCallableParity(name, dtsChecker, dtsSigs, srcChecker, srcSigs, errors) {
  if (dtsSigs.length !== srcSigs.length) {
    errors.push(
      `Signature count mismatch for '${name}': .d.ts has ${dtsSigs.length}, .ts has ${srcSigs.length}`
    )
    return
  }
  for (let i = 0; i < dtsSigs.length; i++) {
    const ds = dtsSigs[i]
    const ss = srcSigs[i]
    if (
      ds.minArgumentCount !== ss.minArgumentCount ||
      ds.parameters.length !== ss.parameters.length
    ) {
      errors.push(
        `Arity mismatch for '${name}': .d.ts accepts ${ds.minArgumentCount}..${ds.parameters.length} args, .ts accepts ${ss.minArgumentCount}..${ss.parameters.length}`
      )
    }
    if (
      isPromiseType(dtsChecker, ds.getReturnType()) !==
      isPromiseType(srcChecker, ss.getReturnType())
    ) {
      errors.push(
        `Async return mismatch for '${name}': .d.ts=${dtsChecker.typeToString(ds.getReturnType())}, .ts=${srcChecker.typeToString(ss.getReturnType())}`
      )
    }
  }
}

function checkClassParity(name, dtsChecker, dtsType, dtsSf, srcChecker, srcType, srcSf, errors) {
  const dtsCtors = dtsType.getConstructSignatures()
  const srcCtors = srcType.getConstructSignatures()
  if (dtsCtors.length === 0 || srcCtors.length === 0) {
    errors.push(`Construct signature mismatch for class '${name}'`)
    return
  }
  const dtsCtor = dtsCtors[0]
  const srcCtor = srcCtors[0]
  if (
    dtsCtor.minArgumentCount !== srcCtor.minArgumentCount ||
    dtsCtor.parameters.length !== srcCtor.parameters.length
  ) {
    errors.push(
      `Constructor arity mismatch for '${name}': .d.ts accepts ${dtsCtor.minArgumentCount}..${dtsCtor.parameters.length} args, .ts accepts ${srcCtor.minArgumentCount}..${srcCtor.parameters.length}`
    )
  }

  const dtsInst = dtsCtor.getReturnType()
  const srcInst = srcCtor.getReturnType()
  const dtsProps = new Map(dtsInst.getProperties().map((prop) => [prop.name, prop]))
  const srcProps = new Map(
    srcInst
      .getProperties()
      .filter((prop) => !isPrivateOrProtected(prop))
      .map((prop) => [prop.name, prop])
  )

  for (const [propName, dProp] of dtsProps) {
    const sProp = srcProps.get(propName)
    if (!sProp) {
      errors.push(`Class member '${name}.${propName}' declared in .d.ts does not exist on .ts`)
      continue
    }
    const dMemberType = dtsChecker.getTypeOfSymbolAtLocation(dProp, dtsSf)
    const sMemberType = srcChecker.getTypeOfSymbolAtLocation(sProp, srcSf)
    const dCalls = dMemberType.getCallSignatures()
    const sCalls = sMemberType.getCallSignatures()
    if (dCalls.length > 0 || sCalls.length > 0) {
      if (dCalls.length === 0 || sCalls.length === 0) {
        errors.push(`Class member '${name}.${propName}' callable mismatch between .d.ts and .ts`)
      } else {
        checkCallableParity(`${name}.${propName}`, dtsChecker, dCalls, srcChecker, sCalls, errors)
      }
    }
  }

  const isErrorClass =
    srcInst.isClassOrInterface() &&
    srcChecker.getBaseTypes(srcInst).some((base) => base.symbol?.name === 'Error')
  for (const propName of srcProps.keys()) {
    if (isErrorClass && INHERITED_ERROR_PROPS.has(propName)) {
      continue
    }
    if (!dtsProps.has(propName)) {
      errors.push(`Public class member '${name}.${propName}' in .ts is missing from .d.ts`)
    }
  }
}

function main() {
  const errors = []
  const src = loadAdapterProgram()
  const dts = loadDtsProgram()

  const adapterPrefix = `${here}${sep}`
  for (const diag of ts.getPreEmitDiagnostics(src.program)) {
    if (diag.file && resolve(diag.file.fileName).startsWith(adapterPrefix)) {
      errors.push(ts.formatDiagnostic(diag, ts.createCompilerHost({})))
    }
  }

  for (const diag of ts.getPreEmitDiagnostics(dts.program)) {
    errors.push(ts.formatDiagnostic(diag, ts.createCompilerHost({})))
  }

  const seenValueDecls = new Map()
  for (const filePath of dts.dtsFiles) {
    const sf = dts.program.getSourceFile(filePath)
    if (!sf) {
      continue
    }
    checkNoAnyOrUnknownInDts(sf, errors)
    if (filePath === barrelDtsPath) {
      continue
    }
    const base = filePath
      .split('/')
      .pop()
      .replace(/\.d\.ts$/, '')
    const barrelText = dts.barrelSf.getText()
    if (!barrelText.includes(`'./${base}'`)) {
      errors.push(`${filePath} is not re-exported from orca-mobile.d.ts`)
    }
    const modSym = dts.checker.getSymbolAtLocation(sf)
    if (modSym) {
      for (const exp of dts.checker.getExportsOfModule(modSym)) {
        if (!isValueSymbol(dts.checker, exp)) {
          continue
        }
        const prev = seenValueDecls.get(exp.name)
        if (prev) {
          errors.push(`Duplicate value declaration '${exp.name}' in ${prev} and ${filePath}`)
        } else {
          seenValueDecls.set(exp.name, filePath)
        }
      }
    }
  }

  for (const [name, sSym] of src.exportsMap) {
    if (isValueSymbol(src.checker, sSym) && !dts.exportsMap.has(name)) {
      errors.push(
        `Missing .d.ts declaration for exported value '${name}' from mobile-adapter/mobile.ts`
      )
    }
  }

  for (const [name, dSym] of dts.exportsMap) {
    if (!isValueSymbol(dts.checker, dSym)) {
      continue
    }
    const sSym = src.exportsMap.get(name)
    if (!sSym || !isValueSymbol(src.checker, sSym)) {
      errors.push(`Declared value '${name}' in .d.ts is not exported by mobile-adapter/mobile.ts`)
      continue
    }
    const dType = dts.checker.getTypeOfSymbolAtLocation(dSym, dts.barrelSf)
    const sType = src.checker.getTypeOfSymbolAtLocation(sSym, src.sf)
    const dCtors = dType.getConstructSignatures()
    const sCtors = sType.getConstructSignatures()
    const dCalls = dType.getCallSignatures()
    const sCalls = sType.getCallSignatures()

    if (dCtors.length > 0 || sCtors.length > 0) {
      checkClassParity(name, dts.checker, dType, dts.barrelSf, src.checker, sType, src.sf, errors)
    } else if (dCalls.length > 0 || sCalls.length > 0) {
      if (dCalls.length === 0 || sCalls.length === 0) {
        errors.push(`Callable kind mismatch for '${name}' between .d.ts and .ts`)
      } else {
        checkCallableParity(name, dts.checker, dCalls, src.checker, sCalls, errors)
      }
    }
  }

  if (errors.length > 0) {
    console.error(
      `ABI parity check failed (${errors.length} issue${errors.length === 1 ? '' : 's'}):`
    )
    for (const err of errors) {
      console.error(`  - ${err}`)
    }
    process.exit(1)
  }
  const valueCount = Array.from(dts.exportsMap.values()).filter((s) =>
    isValueSymbol(dts.checker, s)
  ).length
  console.log(
    `ABI parity OK: ${valueCount} exported values verified across ${dts.dtsFiles.length} .d.ts files.`
  )
}

main()
