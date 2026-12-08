const express = require('express')
const argon2 = require('argon2')
const session = require('express-session')
const fs = require('node:fs/promises')
const console = require('node:console')
require('node:fs')
const path = require('node:path')
const publicDir = path.join(__dirname, 'public')
const pagesDir = path.join(__dirname, 'pages')
const app = express()
const PORT = process.env.PORT || 3210
const USERNAME = process.env.USERNAME
const PASSWORD = process.env.PASSWORD
const BLOCKLIST_SERVICE_URL = (process.env.BLOCKLIST_SERVICE_URL || 'http://blocklist-service:5001').replace(/\/$/, '')
const PROMETHEUS_URL = (process.env.PROMETHEUS_URL || 'http://prometheus:9090').replace(/\/$/, '')
const API_KEY = process.env.BLOCK_API_KEY || process.env.API_KEY;
const Docker = require('dockerode');
const docker = new Docker();

    app.set('trust proxy', 1)
app.use(session({
  name: 'admin.sid',
  secret: process.env.SESSION_SECRET,
  resave: false,
  saveUninitialized: false,
  cookie: {
    httpOnly: true,
    secure: process.env.NODE_ENV === 'production',
    sameSite: 'lax',
    maxAge: 30 * 60 * 1000 // 30 minutes
  }
}))

app.use(express.json())
app.use('/admin', express.static(publicDir, { index: false }))
app.use(express.static(publicDir, { index: false }))

app.get('/', (req, res) => {
    res.redirect('/login')
})

app.get('/login', (req, res) => {
    res.sendFile(path.join(pagesDir, 'loginPage.html'))
})

function requirePageLogin(req, res, next) {
  if (!req.session.user) {
    return res.redirect('/login')
  }
  next()
}

app.get('/panel', requirePageLogin, (req, res) => {
  res.sendFile(path.join(pagesDir, 'panelPage.html'))
})

app.get('/health', (req, res) => {
    res.json({ status: "ok" })
})

app.post('/login', async (req, res) => {
    const { username, password } = req.body || {}

    if (typeof username !== 'string' || typeof password !== 'string') {
        return res.status(400).send('Username and password are required.')
    }

    if (username !== USERNAME) {
        return res.status(401).send('Unauthorized')
    }

    try {
        const isMatch = await argon2.verify(PASSWORD, password)
        if (!isMatch) {
            return res.status(401).send('Unauthorized')
        }
        req.session.user = username
        res.send('Login successful.')
    } catch (error) {
        console.error('Error occurred while verifying password:', error)
        res.status(500).send('Internal Server Error')
    }
})

app.post('/logout', (req, res) => {
  req.session.destroy((error) => {
    if (error) {
      return res.status(500).send('Could not log out.')
    }

    res.clearCookie('connect.sid', { path: '/' })
    res.send('Logged out.')
  })
})

async function queryPrometheus(query) {
    const url = new URL('/api/v1/query', PROMETHEUS_URL)
    url.searchParams.set('query', query)

    const response = await fetch(url, { signal: AbortSignal.timeout(5000) })
    if (!response.ok) {
        throw new Error(`Prometheus returned HTTP ${response.status}`)
    }

    const result = await response.json()
    if (result.status !== 'success') {
        throw new Error(result.error || 'Prometheus query failed')
    }

    return result.data.result
}

function parsePrometheusResult(cpu, memory, started) {
    const containers = new Map()
    const getContainer = (id, name) => {
        if (!containers.has(id)) {
            containers.set(id, {
                id,
                name: name ? name.replace(/^\//, '') : id,
                cpu: null,
                memory: null,
                uptime: null,
                startedAt: null
            })
        } else if (name) {
            containers.get(id).name = name.replace(/^\//, '')
        }
        return containers.get(id)
    }

    for (const metric of cpu) {
        const container = getContainer(metric.metric.id, metric.metric.name)
        container.cpu = Number(metric.value[1])
    }

    for (const metric of memory) {
        const container = getContainer(metric.metric.id, metric.metric.name)
        container.memory = Number(metric.value[1])
    }

    for (const metric of started) {
        const container = getContainer(metric.metric.id, metric.metric.name)
        const startedTimestamp = Number(metric.value[1]);
        container.startedAt = new Date(startedTimestamp * 1000).toISOString().split('.')[0]; // no need to get millisecond accuracy since uptime is in seconds anyway in cAdvisor

        const uptimeMs = Date.now() - (startedTimestamp * 1000);
        container.uptime = msToTime(uptimeMs);
    }

    return containers
}

function msToTime(duration) {
    const totalSeconds = Math.floor(duration / 1000);
    const days = Math.floor(totalSeconds / 86400);
    const hours = Math.floor((totalSeconds % 86400) / 3600);
    const minutes = Math.floor((totalSeconds % 3600) / 60);
    const seconds = totalSeconds % 60;

    const pad = n => String(n).padStart(2, '0');

    return days > 0
        ? `${days}d ${pad(hours)}h:${pad(minutes)}m:${pad(seconds)}s`
        : `${pad(hours)}h:${pad(minutes)}m:${pad(seconds)}s`;
}

app.get('/container_status', async (req, res) => {
    if (!req.session.user) {
        return res.status(401).send('Unauthorized')
    }
    try {
        const [cpu, memory, started] = await Promise.all([
            queryPrometheus(
                'sum by (id, name) (rate(container_cpu_usage_seconds_total{name!=""}[5m]))'
            ),
            queryPrometheus(
                'sum by (id, name) (container_memory_working_set_bytes{name!=""})'
            ),
            queryPrometheus(
                'max by (id, name) (container_start_time_seconds{name!=""})'
            )
        ])

        const containers = parsePrometheusResult(cpu, memory, started)

        return res.json({ containers: Array.from(containers.values()) })
    } catch (error) {
        console.error('Failed to query Prometheus:', error)
        return res.status(502).json({ error: 'Could not retrieve container metrics' })
    }
})

// copied from infra/README.md
async function gatewayctl(cmd) {           // 'status' | 'rollback' | 'discard'
    const exec = await docker.getContainer('gateway').exec(
        { Cmd: ['gatewayctl', cmd], AttachStdout: true, AttachStderr: true });
    const stream = await exec.start({});
    const out = []; docker.modem.demuxStream(stream, { write: c => out.push(c) }, { write: () => {} });
    await new Promise(r => stream.on('end', r));
    const { ExitCode } = await exec.inspect();
    if (ExitCode !== 0) throw new Error(`gatewayctl ${cmd} failed`);
    return JSON.parse(Buffer.concat(out).toString());  // {active, standby, updated, remove}
}
async function removeColour(colour) {      // call AFTER sending the HTTP response
    const list = await docker.listContainers({ all: true,
        filters: { label: [`com.docker.compose.project=app-${colour}`] } });
    const self = process.env.HOSTNAME;       // own container id prefix
    list.sort((a, b) => a.Id.startsWith(self) - b.Id.startsWith(self));   // self last
    for (const c of list) await docker.getContainer(c.Id).remove({ force: true });
}

// hopefully works in deployment
app.post('/ROLLBACK', async (req, res) => {
    if (!req.session.user) {
        return res.status(401).send('Unauthorized')
    }
    try {
        const result = await gatewayctl('rollback');
        res.json(result);
        removeColour(result.remove);
    } catch (error) {
        console.error('Failed to rollback:', error)
        return res.status(502).send('Could not rollback')
    }
})

app.post('/DISCARDOLD', async (req, res) => {
    if (!req.session.user) {
        return res.status(401).send('Unauthorized')
    }
    try {
        const result = await gatewayctl('discard');
        res.json(result);
        removeColour(result.remove);
    } catch (error) {
        console.error('Failed to discard old:', error)
        return res.status(502).send('Could not discard old')
    }
})

app.post('/RESET_BLOCKLIST', async (req, res) => {
    if (!req.session.user) {
        return res.status(401).send('Unauthorized')
    }
    try {
        const response = await fetch(`${BLOCKLIST_SERVICE_URL}/reset`, {
            method: 'POST',
            headers: {
                'x-api-key': API_KEY
            }
        })
        return res.status(response.status)
            .set('Content-Type', response.headers.get('content-type'))
            .send(await response.text())
    } catch (error) {
        console.error('Failed to reset blocklist:', error)
        return res.status(502).send('Could not reach the blocklist service.')
    }
})

app.post('/WHITELIST', async (req, res) => {
    if (!req.session.user) {
        return res.status(401).send('Unauthorized')
    }

    try {
        const body = req.body
        const response = await fetch(`${BLOCKLIST_SERVICE_URL}/whitelist`, {
            method: 'POST',
            headers: {
                'Content-Type': 'application/json',
                'x-api-key': API_KEY
            },
            body: JSON.stringify(body)
        })
        return res.status(response.status)
            .set('Content-Type', response.headers.get('content-type'))
            .send(await response.text())
    } catch (error) {
        console.error('Failed to access blocklist service:', error)
        return res.status(502).send('Could not reach the blocklist service.')
    }
})

app.post('/BLOCK', async (req, res) => {
    if (!req.session.user) {
        return res.status(401).send('Unauthorized')
    }
    try {
        const body = req.body
        const response = await fetch(`${BLOCKLIST_SERVICE_URL}/block`, {
            method: 'POST',
            headers: {
                'Content-Type': 'application/json',
                'x-api-key': API_KEY
            },
            body: JSON.stringify(body)
        })

        return res.status(response.status)
            .set('Content-Type', response.headers.get('content-type'))
            .send(await response.json())
    } catch (error) {
        console.error('Failed to access blocklist service:', error)
        return res.status(502).send('Could not reach the blocklist service.')
    }
})

app.get('/WHITELIST', async (req, res) => {
    if (!req.session.user) {
        return res.status(401).send('Unauthorized')
    }
    
    try {
        const response = await fetch(`${BLOCKLIST_SERVICE_URL}/whitelist`, {
            method: 'GET',
            headers: {
                'x-api-key': API_KEY
            }
        })
        return res.status(response.status)
            .set('Content-Type', response.headers.get('content-type'))
            .send(await response.json())
    } catch (error) {
        console.error('Failed to access blocklist service:', error)
        return res.status(502).send('Could not reach the blocklist service.')
    }
})

app.get('/BLOCKED', async (req, res) => {
    if (!req.session.user) {
        return res.status(401).send('Unauthorized')
    }
    try {
        const response = await fetch(`${BLOCKLIST_SERVICE_URL}/blocked`, {
            method: 'GET',
            headers: {
                'x-api-key': API_KEY
            }
        })

        return res.status(response.status)
            .set('Content-Type', response.headers.get('content-type'))
            .send(await response.json())
    } catch (error) {
        console.error('Failed to access blocklist service:', error)
        return res.status(502).send('Could not reach the blocklist service.')
    }
})

if (require.main === module) {
    app.listen(PORT, () => {
        console.log(`Gateway is running on port ${PORT}`)
    })
}

module.exports = { app }