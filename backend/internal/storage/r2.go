// Package storage lets apps upload files straight to Cloudflare R2 (or any
// S3-compatible store) with short-lived signed links, and keeps track of them.
//
// File contents never pass through this server, except the first few hundred
// bytes, which are read to check that a file is what it claims to be.
package storage

import (
	"context"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"time"

	"github.com/aws/aws-sdk-go-v2/aws"
	awshttp "github.com/aws/aws-sdk-go-v2/aws/transport/http"
	"github.com/aws/aws-sdk-go-v2/credentials"
	"github.com/aws/aws-sdk-go-v2/service/s3"
)

// Bucket is one of our three storage areas.
type Bucket string

const (
	Media        Bucket = "media"        // public through the CDN
	Chat         Bucket = "chat"         // private: the two people in a chat
	Verification Bucket = "verification" // private: the reviewer only
)

// Config configures the R2 client.
type Config struct {
	Endpoint        string
	Region          string
	AccessKeyID     string
	SecretAccessKey string
	Buckets         map[Bucket]string // real bucket names
	PublicBaseURL   string            // of the media bucket
	UsePathStyle    bool
	URLTTL          time.Duration
}

// R2 wraps an S3 client pointed at Cloudflare R2.
type R2 struct {
	client        *s3.Client
	presigner     *s3.PresignClient
	buckets       map[Bucket]string
	publicBaseURL string
	ttl           time.Duration
}

// New builds an R2 client. It performs no network I/O.
func New(cfg Config) (*R2, error) {
	switch {
	case cfg.Endpoint == "":
		return nil, errors.New("storage: endpoint is required")
	case cfg.AccessKeyID == "" || cfg.SecretAccessKey == "":
		return nil, errors.New("storage: access key id and secret are required")
	case cfg.PublicBaseURL == "":
		return nil, errors.New("storage: public base URL is required")
	case cfg.URLTTL <= 0:
		return nil, errors.New("storage: URL TTL must be positive")
	}
	used := map[string]bool{}
	for _, b := range []Bucket{Media, Chat, Verification} {
		name := cfg.Buckets[b]
		if name == "" || used[name] { // sharing one would make private files public
			return nil, fmt.Errorf("storage: the %s bucket needs its own name", b)
		}
		used[name] = true
	}
	region := cfg.Region
	if region == "" {
		region = "auto"
	}

	awsCfg := aws.Config{
		Region:      region,
		Credentials: credentials.NewStaticCredentialsProvider(cfg.AccessKeyID, cfg.SecretAccessKey, ""),
		// Only send/verify checksums when an operation requires them. Default
		// CRC32 trailers would otherwise leak into presigned URLs and some
		// S3-compatible stores reject them.
		RequestChecksumCalculation: aws.RequestChecksumCalculationWhenRequired,
		ResponseChecksumValidation: aws.ResponseChecksumValidationWhenRequired,
	}
	client := s3.NewFromConfig(awsCfg, func(o *s3.Options) {
		o.BaseEndpoint = aws.String(cfg.Endpoint)
		o.UsePathStyle = cfg.UsePathStyle
	})
	return &R2{
		client:        client,
		presigner:     s3.NewPresignClient(client),
		buckets:       cfg.Buckets,
		publicBaseURL: strings.TrimRight(cfg.PublicBaseURL, "/"),
		ttl:           cfg.URLTTL,
	}, nil
}

// presignPut returns a link that accepts exactly one file of this type and size.
func (r *R2) presignPut(ctx context.Context, b Bucket, key, contentType string, size int64) (url string, headers map[string]string, err error) {
	req, err := r.presigner.PresignPutObject(ctx, &s3.PutObjectInput{
		Bucket:        aws.String(r.buckets[b]),
		Key:           aws.String(key),
		ContentType:   aws.String(contentType),
		ContentLength: aws.Int64(size),
		// Without this, the link could replace the file after we checked it.
		IfNoneMatch: aws.String("*"),
	}, s3.WithPresignExpires(r.ttl))
	if err != nil {
		return "", nil, fmt.Errorf("presign upload: %w", err)
	}
	return req.URL, map[string]string{"Content-Type": contentType, "If-None-Match": "*"}, nil
}

func (r *R2) presignGet(ctx context.Context, b Bucket, key string) (string, error) {
	return r.presignGetFor(ctx, b, key, r.ttl)
}

func (r *R2) presignGetFor(ctx context.Context, b Bucket, key string, ttl time.Duration) (string, error) {
	req, err := r.presigner.PresignGetObject(ctx, &s3.GetObjectInput{
		Bucket: aws.String(r.buckets[b]), Key: aws.String(key),
	}, s3.WithPresignExpires(ttl))
	if err != nil {
		return "", fmt.Errorf("presign download: %w", err)
	}
	return req.URL, nil
}

// PublicURL returns the CDN link of a file in the media bucket.
func (r *R2) PublicURL(key string) string {
	return r.publicBaseURL + "/" + key
}

// Origins returns the scheme and host of every address our files are served
// from, for a page's security policy.
func (r *R2) Origins() ([]string, error) {
	links := []string{r.publicBaseURL}
	private, err := r.presignGet(context.Background(), Verification, "x")
	if err != nil {
		return nil, err
	}
	var out []string
	for _, link := range append(links, private) {
		u, err := url.Parse(link)
		if err != nil {
			return nil, err
		}
		out = append(out, u.Scheme+"://"+u.Host)
	}
	return out, nil
}

var errNoObject = errors.New("file does not exist")

// inspect returns a stored file's size and its type judged by its contents.
func (r *R2) inspect(ctx context.Context, b Bucket, key string) (size int64, contentType string, err error) {
	out, err := r.client.GetObject(ctx, &s3.GetObjectInput{
		Bucket: aws.String(r.buckets[b]),
		Key:    aws.String(key),
		Range:  aws.String("bytes=0-511"),
	})
	if err != nil {
		var respErr *awshttp.ResponseError
		if errors.As(err, &respErr) && respErr.HTTPStatusCode() == http.StatusNotFound {
			return 0, "", errNoObject
		}
		return 0, "", fmt.Errorf("read %s file: %w", b, err)
	}
	defer out.Body.Close()
	head, err := io.ReadAll(io.LimitReader(out.Body, 512))
	if err != nil {
		return 0, "", fmt.Errorf("read %s file: %w", b, err)
	}
	// "bytes 0-511/48213"
	_, total, ok := strings.Cut(aws.ToString(out.ContentRange), "/")
	if size, err = strconv.ParseInt(total, 10, 64); !ok || err != nil {
		return 0, "", fmt.Errorf("unexpected content range %q", aws.ToString(out.ContentRange))
	}
	if len(head) >= 12 && string(head[4:12]) == "ftypM4A " { // Go does not know this one
		return size, "audio/mp4", nil
	}
	return size, http.DetectContentType(head), nil
}

// remove deletes a file. Deleting one that does not exist succeeds.
func (r *R2) remove(ctx context.Context, b Bucket, key string) error {
	_, err := r.client.DeleteObject(ctx, &s3.DeleteObjectInput{
		Bucket: aws.String(r.buckets[b]), Key: aws.String(key),
	})
	return err
}
