process.env.SESSION_SECRET = process.env.SESSION_SECRET || 'test-secret'
const argon2 = require('argon2')
const nativeFetch = global.fetch
let app

beforeAll(async () => {
  process.env.USERNAME = 'test-user'
  process.env.PASSWORD = await argon2.hash('test-password')
  process.env.SESSION_SECRET = 'test-secret'
  process.env.API_KEY = 'test-api-key'
  process.env.BLOCKLIST_SERVICE_URL = 'http://blocklist-service:5001'

  jest.resetModules()
  app = require('./adminService').app
})

describe('GET /health', () => {
  test('returns an ok status', async () => {
    const server = app.listen(0)

    try {
        await new Promise((resolve, reject) => {
            server.once('listening', resolve)
            server.once('error', reject)
        })

        const { port } = server.address()
        const response = await fetch(`http://127.0.0.1:${port}/health`)

        expect(response.status).toBe(200)
        await expect(response.json()).resolves.toEqual({ status: 'ok' })
        } finally {
            await new Promise((resolve, reject) => {
            server.close((error) => error ? reject(error) : resolve())
        })
    }
  })
})

describe('POST /login', () => {
  test('returns 400 if username or password is missing', async () => {
    const server = app.listen(0)

    try {
        await new Promise((resolve, reject) => {
        server.once('listening', resolve)
        server.once('error', reject)
        })

        const { port } = server.address()
        const response = await fetch(`http://127.0.0.1:${port}/login`, {
            method: 'POST',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({})
        })
        
        expect(response.status).toBe(400)
        await expect(response.text()).resolves.toEqual('Username and password are required.')

    } finally {
        await new Promise((resolve, reject) => {
        server.close((error) => error ? reject(error) : resolve())
        })
    }
  })

  test('returns 401 with wrong credentials', async () => {
    const server = app.listen(0)

    try {
        await new Promise((resolve, reject) => {
        server.once('listening', resolve)
        server.once('error', reject)
        })

        const { port } = server.address()
        const response = await fetch(`http://127.0.0.1:${port}/login`, {
            method: 'POST',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({
                username: "wrong",
                password: "wrong"
            })
        })

        expect(response.status).toBe(401)
        await expect(response.text()).resolves.toEqual('Unauthorized')
    } finally {
        await new Promise((resolve, reject) => {
        server.close((error) => error ? reject(error) : resolve())
        })
    }
  })

  test('returns 200 with correct credentials', async () => {
    const server = app.listen(0)

    try {
        await new Promise((resolve, reject) => {
        server.once('listening', resolve)
        server.once('error', reject)
        })

        const { port } = server.address()
        const response = await fetch(`http://127.0.0.1:${port}/login`, {
            method: 'POST',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({
                username: process.env.USERNAME,
                password: 'test-password'
            })
        })

        expect(response.status).toBe(200)
        await expect(response.text()).resolves.toEqual('Login successful.')
    } finally {
        await new Promise((resolve, reject) => {
        server.close((error) => error ? reject(error) : resolve())
        })
    }
  })
})

describe('POST /logout', () => {
  test('logouts', async () => {
    const server = app.listen(0)

    try {
        await new Promise((resolve, reject) => {
            server.once('listening', resolve)
            server.once('error', reject)
        })

        const { port } = server.address()
        const response = await fetch(`http://127.0.0.1:${port}/login`, {
            method: 'POST',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({
                username: process.env.USERNAME,
                password: 'test-password'
            })
        })

        const response2 = await fetch(`http://127.0.0.1:${port}/logout`, {
            method: 'POST',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({})
        })

        expect(response2.status).toBe(200)
        await expect(response2.text()).resolves.toEqual('Logged out.')
        } finally {
            await new Promise((resolve, reject) => {
            server.close((error) => error ? reject(error) : resolve())
        })
    }
  })

  // not gonna figure out how to test container status due to cAdvisor and Prometheus stuff, maybe later idk.
  // also includes the blocklist stuff since in different containers
})