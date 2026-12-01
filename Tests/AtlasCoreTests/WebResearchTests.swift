import Foundation
import Security
import Testing
@testable import AtlasCore

@Suite struct WebResearchTests {
  @Test func cancelledAttemptsConsumeBudgetAndNeverPublishLateResults()throws {
    let dir=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer{try? FileManager.default.removeItem(at:dir)}
    let store=try AtlasStore(directory:dir)
    let l=try store.createResearch()
    for _ in 0..<2 {
      let a=try store.beginResearchAttempt(l.id,search:true,input:"状态恢复")
      _=try store.finishResearchAttempt(l.id,attempt:a.id,error:"超时")
    }
    #expect(throws:(any Error).self){try store.beginResearchAttempt(l.id,search:true,input:"再试一次")}
    let url=try ExternalResearch.address("https://example.org/article")
    let p=try ExternalResearch.pasted("甲。乙。甲。",url:url)
    let a=try store.beginResearchAttempt(l.id,search:false,input:url.absoluteString)
    _=try store.cancelResearch(l.id)
    #expect(try store.finishResearchAttempt(l.id,attempt:a.id,page:p).pages.isEmpty)
    #expect(try store.latestResearch()?.cancelled==true)
    let ref=try store.freezeWeb(p,quote:"甲。",offset:4,save:false)
    let old=try #require(try store.frozenWeb(reference:ref))
    #expect(old.selectedRange==NSRange(location:4,length:2))
    #expect(!old.saved)
    #expect(try store.atlasMap().entries.isEmpty)
    _=try store.freezeWeb(p,quote:p.text,save:true)
    #expect(try store.atlasMap().entries.map(\.target)==[old.id])
    let run=try store.start(question:"这个材料说了什么？",referenceID:ref)
    #expect(run.sourceQuote=="甲。")
    #expect(try store.frozenWeb(reference:ref)?.body==p.text)
  }

  @Test(.enabled(if:ProcessInfo.processInfo.environment["ATLAS_PUBLIC_RESEARCH_CHECK"]=="1"))
  func publicSearchAndFetch()async throws {
    // Both opt-in cases use public documentation and the application's saved credential.
    var previous=DarwinBoolean(true)
    SecKeychainGetUserInteractionAllowed(&previous)
    SecKeychainSetUserInteractionAllowed(false)
    defer {SecKeychainSetUserInteractionAllowed(previous.boolValue)}
    let item:[String:Any]=[kSecClass as String:kSecClassGenericPassword,
      kSecAttrService as String:"LivingAtlas.ModelCredential",
      kSecAttrAccount as String:"https://api.deepseek.com/chat/completions",
      kSecReturnData as String:true,kSecUseAuthenticationUI as String:kSecUseAuthenticationUIFail]
    var raw:CFTypeRef?
    let status=SecItemCopyMatching(item as CFDictionary,&raw)
    guard status==errSecSuccess,let data=raw as? Data,let key=String(data:data,encoding:.utf8) else {throw ServiceError.keychain(status)}
    let useRFC = ProcessInfo.processInfo.environment["ATLAS_PUBLIC_RESEARCH_SOURCE"] == "rfc"
    let query = useRFC ? "HTTP Semantics RFC 9110 site:rfc-editor.org" : "site:developer.android.com SavedStateHandle"
    let candidates: [ResearchCandidate]
    do {
      candidates = try await ExternalResearch.search(query, key: key)
    } catch {
      Issue.record("公开搜索失败：\(error)")
      return
    }
    print("公开搜索返回 \(candidates.count) 个候选")
    _ = try #require(candidates.first)
    for candidate in candidates.prefix(3) {
      do {
        let page = try await ExternalResearch.fetch(candidate.url, query: query, key: key)
        #expect(!page.text.isEmpty)
        print("公开读取成功 \(candidate.url.absoluteString)，\(page.text.utf8.count) 字节，SHA256 \(atlasHash(Data(page.text.utf8)))")
        return
      } catch ServiceError.http(404) {
        print("公开读取 HTTP 404：\(candidate.url.absoluteString)")
      } catch {
        Issue.record("公开读取失败 \(candidate.url.absoluteString)：\(error)")
        return
      }
    }
    Issue.record("已尝试的候选均未返回可用页面")
  }
}
