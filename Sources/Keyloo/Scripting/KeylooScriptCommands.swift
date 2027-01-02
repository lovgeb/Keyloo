import Foundation

@objc(KeylooRunMacroScriptCommand)
public final class KeylooRunMacroScriptCommand: NSScriptCommand {
    override public func performDefaultImplementation() -> Any? {
        let target = directParameter as? String
        let repeatCount = (evaluatedArguments?["repeatCount"] as? NSNumber)?.intValue
        suspendExecution()
        Task { @MainActor in
            let outcome = await AppleScriptTriggerBridge.shared.runMacro(
                target: target,
                repeatCount: repeatCount
            )
            switch outcome {
            case .success(let summary):
                self.resumeExecution(withResult: summary)
            case .failure(let error):
                self.scriptErrorNumber = error.scriptErrorNumber
                self.scriptErrorString = error.errorDescription
                self.resumeExecution(withResult: nil)
            }
        }
        return nil
    }
}

@objc(KeylooListMacrosScriptCommand)
public final class KeylooListMacrosScriptCommand: NSScriptCommand {
    override public func performDefaultImplementation() -> Any? {
        suspendExecution()
        Task { @MainActor in
            let outcome = AppleScriptTriggerBridge.shared.listMacros()
            switch outcome {
            case .success(let names):
                self.resumeExecution(withResult: names)
            case .failure(let error):
                self.scriptErrorNumber = error.scriptErrorNumber
                self.scriptErrorString = error.errorDescription
                self.resumeExecution(withResult: nil)
            }
        }
        return nil
    }
}
