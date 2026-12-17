/** Import the shipped entry so invalid module-level storage declarations fail in tests. */
import { describe, expect, it } from 'vitest'
import { Config, balanceOrigin } from '../src/index.ts'
import { isVolatile } from '@deepseek-ai/cosmokit'

describe('balance entry configuration', () => {
  it('loads the built-in entry with bounded refresh and history defaults', () => {
    const config = Config({})
    expect(config).toMatchObject({ historyLimit: 864001, displayLimit: 240 })
    expect(isVolatile(config.refreshSeconds) ? config.refreshSeconds.get() : config.refreshSeconds).toBe(15)
    expect(isVolatile(config.enabled) ? config.enabled.get() : config.enabled).toBe(true)
    expect(isVolatile(config.source) ? config.source.get() : config.source).toBe('api')
    expect(isVolatile(config.autoCleanup) ? config.autoCleanup.get() : config.autoCleanup).toBe('age')
    expect(isVolatile(config.retainDays) ? config.retainDays.get() : config.retainDays).toBe(30)
    expect(() => Config({ refreshSeconds: 0 })).toThrow()
    expect(() => Config({ refreshSeconds: 2 })).toThrow()
    expect(() => Config({ refreshSeconds: 2.5 })).toThrow()
    expect(() => Config({ refreshSeconds: 3 })).not.toThrow()
    expect(() => Config({ displayLimit: 1001 })).toThrow()
  })

  it('follows the origin of DEEPSEEK_BASE_URL unless baseURL is explicit', () => {
    expect(balanceOrigin(undefined, undefined).href).toBe('https://api.deepseek.com/')
    expect(balanceOrigin(undefined, '').href).toBe('https://api.deepseek.com/')
    expect(balanceOrigin(undefined, 'https://gateway.example/v1/anthropic').href).toBe('https://gateway.example/')
    expect(balanceOrigin(undefined, 'http://127.0.0.1:8080/anthropic').href).toBe('http://127.0.0.1:8080/')
    expect(balanceOrigin('https://api.deepseek.com', 'https://gateway.example/v1').href).toBe('https://api.deepseek.com/')
    expect(() => balanceOrigin(undefined, 'ftp://gateway.example/')).toThrow()
    expect(() => balanceOrigin('https://api.deepseek.com/v1', undefined)).toThrow()
    expect(Config({}).baseURL).toBeUndefined()
  })
})
